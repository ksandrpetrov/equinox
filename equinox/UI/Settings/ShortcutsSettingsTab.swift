import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
import SwiftUI

struct ShortcutsSettingsTab: View {
    var searchText: String = ""
    @State private var assignedShortcut = KeyboardShortcuts.getShortcut(for: .togglePanel)
    @State private var recorderFeedback: ShortcutRecorderFeedback = .idle

    var body: some View {
        let results = ShortcutReference.search(searchText, assignedKeys: assignedShortcut?.description)

        SettingsDetailScaffold(tab: .shortcuts, showsNoResults: !results.showsGlobal && results.panel.isEmpty && results.grid.isEmpty) {
            if results.showsGlobal {
                SettingsSection(String(localized: "In Any App", bundle: .equinox, comment: "Scope of the global shortcut")) {
                    SettingsRow(title: String(localized: "Show or hide Equinox", bundle: .equinox, comment: "Action for the global shortcut")) {
                        EquinoxShortcutRecorder(shortcut: $assignedShortcut, feedback: $recorderFeedback)
                            .frame(width: EquinoxDesign.ControlWidth.shortcutRecorder, height: EquinoxDesign.ControlWidth.shortcutRecorderHeight)
                    }
                    recordingGuidance
                }
            }
            if !results.panel.isEmpty {
                shortcutSection(String(localized: "In the Panel", bundle: .equinox, comment: "Commands while the panel is open"), rows: results.panel)
            }
            if !results.grid.isEmpty {
                shortcutSection(String(localized: "In the Calendar Grid", bundle: .equinox, comment: "Commands when the date grid has focus"), rows: results.grid)
            }
        }
    }

    private var recordingGuidance: some View {
        ZStack(alignment: .topLeading) {
            // Reserve two lines for feedback while allowing longer menu-conflict messages to wrap.
            Text(verbatim: " ").lineLimit(2, reservesSpace: true).hidden().accessibilityHidden(true)
            switch recorderFeedback {
            case .idle:
                Text(String(localized: "Use ⌘, ⌃, or ⌥ with another key, or press a function key (F1–F20).", bundle: .equinox,
                            comment: "Accepted global shortcuts"))
            case .recording:
                Text(String(localized: "Press Esc to cancel recording.", bundle: .equinox, comment: "How to cancel shortcut capture"))
            case .invalid(let message):
                Label {
                    Text(message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(EquinoxDesign.ColorToken.warningText)
                        .accessibilityHidden(true)
                }
            }
        }
        .font(.callout)
        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, SettingsDesign.rowVerticalPadding)
    }

    private func shortcutSection(_ title: String, rows: [ShortcutReference]) -> some View {
        SettingsSection(title) {
            ForEach(rows) { row in
                if row.id != rows.first?.id { SettingsDivider() }
                HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingMD) {
                    Text(row.title)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(verbatim: row.keyDescription)
                        .font(.body.weight(.medium))
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .fixedSize()
                }
                .padding(.vertical, EquinoxDesign.spacingXS + EquinoxDesign.spacingMicro)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: "\(row.title), \(row.spokenKeys)"))
            }
        }
    }
}

struct ShortcutReference: Identifiable {
    let title: String
    let keys: [String]
    private let spoken: String?
    private let keyword: String?
    var id: [String] { keys }
    var spokenKeys: String { spoken ?? keyDescription }
    var keyDescription: String { keys.joined(separator: " / ") }

    private init(_ title: String, _ keys: String..., spoken: String? = nil, keyword: String? = nil) {
        self.title = title
        self.keys = keys
        self.spoken = spoken
        self.keyword = keyword
    }

    private static var eventFormTitle: String {
        String(localized: "New event or resume draft", bundle: .equinox, comment: "The event form resumes a collapsed draft")
    }

    private static var panelShortcuts: [ShortcutReference] {
        [
            ShortcutReference(eventFormTitle, "⌘N", spoken: "Command N", keyword: "New Event"),
            ShortcutReference(String(localized: "Go to Today", bundle: .equinox, comment: "Select today's date"), "T", keyword: "Go to Today"),
            ShortcutReference(String(localized: "Go to Date", bundle: .equinox, comment: "Calendar date navigator title"),
                              "⇧⌘T", spoken: String(localized: "Shift, Command and T", bundle: .equinox, comment: "Spoken date navigator shortcut")),
            ShortcutReference(String(localized: "Pin or unpin the panel", bundle: .equinox, comment: "Toggle panel pinning"), "P", keyword: "Pin Equinox"),
            ShortcutReference(String(localized: "Settings", bundle: .equinox, comment: "Open settings"), "⌘,",
                              spoken: String(localized: "Command and comma", bundle: .equinox, comment: "Spoken settings shortcut"), keyword: "Preferences")
        ]
    }

    private static var gridShortcuts: [ShortcutReference] {
        [
            ShortcutReference(String(localized: "Previous or next day", bundle: .equinox, comment: "Calendar grid navigation"), "←", "→",
                              spoken: String(localized: "Left or Right Arrow", bundle: .equinox, comment: "Spoken day navigation shortcut")),
            ShortcutReference(String(localized: "Previous or next week", bundle: .equinox, comment: "Calendar grid navigation"), "↑", "↓",
                              spoken: String(localized: "Up or Down Arrow", bundle: .equinox, comment: "Spoken week navigation shortcut")),
            ShortcutReference(String(localized: "Previous or next month", bundle: .equinox, comment: "Calendar grid navigation"), "⌥←", "⌥→",
                              spoken: String(localized: "Option and Left or Right Arrow", bundle: .equinox, comment: "Spoken month navigation shortcut")),
            ShortcutReference(String(localized: "Previous or next year", bundle: .equinox, comment: "Calendar grid navigation"), "⌥⇧←", "⌥⇧→",
                              spoken: String(localized: "Option, Shift and Left or Right Arrow", bundle: .equinox, comment: "Spoken year navigation shortcut")),
            ShortcutReference(eventFormTitle, "↩", spoken: "Return", keyword: "New Event")
        ]
    }

    static func search(_ searchText: String, assignedKeys: String?) -> (showsGlobal: Bool, panel: [Self], grid: [Self]) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let panelRows = panelShortcuts
        let gridRows = gridShortcuts
        guard !query.isEmpty else { return (true, panelRows, gridRows) }

        let matchesAssignedKeys = assignedKeys?.caseInsensitiveCompare(query) == .orderedSame
        let exactPanel = panelRows.filter { $0.hasKey(query) }
        let exactGrid = gridRows.filter { $0.hasKey(query) }
        if matchesAssignedKeys || !exactPanel.isEmpty || !exactGrid.isEmpty {
            return (matchesAssignedKeys, exactPanel, exactGrid)
        }

        let showsGlobal = SettingsSearchFilter.matches(
            searchText: query, keywords: "In Any App", "Global Shortcut", "Keyboard shortcut",
            "Show or hide the Equinox panel from anywhere", "Show or hide Equinox", "Works in any app"
        )
        let showsPanel = SettingsSearchFilter.matches(searchText: query, keywords: "In the Panel", "Panel Shortcuts")
        let showsGrid = SettingsSearchFilter.matches(searchText: query, keywords: "In the Calendar Grid", "Calendar grid")
        return (showsGlobal, showsPanel ? panelRows : panelRows.filter { $0.matches(query) },
                showsGrid ? gridRows : gridRows.filter { $0.matches(query) })
    }

    private func hasKey(_ query: String) -> Bool {
        keys.contains { $0.caseInsensitiveCompare(query) == .orderedSame }
    }

    @MainActor static func commandTitle(for shortcut: KeyboardShortcuts.Shortcut, commandCharacter: String?) -> String? {
        var keys = [shortcut.description]
        // Some layouts use a different letter on the same key while Command is held.
        if shortcut.modifiers.contains(.command), let commandCharacter {
            keys.append(shortcut.modifiers.ks_symbolicRepresentation + commandCharacter)
        }
        return (panelShortcuts + gridShortcuts).first { row in keys.contains(where: row.hasKey) }?.title
    }

    private func matches(_ query: String) -> Bool {
        if [title, keyDescription, spokenKeys].contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
        guard let keyword else { return false }
        return SettingsSearchFilter.matches(searchText: query, keywords: keyword)
    }
}

enum ShortcutRecorderFeedback: Equatable {
    case idle
    case recording
    case invalid(String)
}

private struct EquinoxShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: KeyboardShortcuts.Shortcut?
    @Binding var feedback: ShortcutRecorderFeedback

    func makeNSView(context: Context) -> ShortcutRecorderView {
        ShortcutRecorderView(frame: .zero)
    }

    func updateNSView(_ nsView: ShortcutRecorderView, context: Context) {
        nsView.update(shortcut: shortcut, onFeedback: { feedback = $0 }) { value in
            KeyboardShortcuts.setShortcut(value, for: .togglePanel)
            shortcut = value
        }
    }
}

@MainActor
private final class ShortcutRecorderView: NSView {
    private let captureButton = ShortcutCaptureButton()
    private let clearButton = NSButton()
    private lazy var captureTrailing = captureButton.trailingAnchor.constraint(equalTo: trailingAnchor)

    override init(frame: NSRect) {
        super.init(frame: frame)

        captureButton.bezelStyle = .rounded
        captureButton.setButtonType(.momentaryPushIn)
        captureButton.font = .systemFont(ofSize: NSFont.systemFontSize)
        captureButton.toolTip = String(localized: "Click to record a shortcut", bundle: .equinox, comment: "Shortcut recorder help")
        captureButton.setAccessibilityLabel(String(localized: "Keyboard shortcut", bundle: .equinox, comment: ""))
        clearButton.isBordered = false
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.toolTip = String(localized: "Clear shortcut", bundle: .equinox, comment: "Shortcut recorder clear button")
        clearButton.setAccessibilityLabel(String(localized: "Clear shortcut", bundle: .equinox, comment: "Shortcut recorder clear button"))
        clearButton.target = captureButton
        clearButton.action = #selector(ShortcutCaptureButton.clearShortcut)

        for view in [captureButton, clearButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            captureButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            captureButton.topAnchor.constraint(equalTo: topAnchor),
            captureButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            captureTrailing,
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: EquinoxDesign.toolbarButtonSize),
            clearButton.heightAnchor.constraint(equalTo: heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(shortcut: KeyboardShortcuts.Shortcut?, onFeedback: @escaping (ShortcutRecorderFeedback) -> Void,
                onCommit: @escaping (KeyboardShortcuts.Shortcut?) -> Void) {
        captureButton.onFeedback = onFeedback
        captureButton.onCommit = onCommit
        captureButton.currentShortcut = shortcut
        if !captureButton.isRecording {
            captureButton.title = shortcut?.description ?? String(localized: "Record Shortcut", bundle: .equinox, comment: "Shortcut recorder empty state")
        }
        clearButton.isHidden = shortcut == nil
        captureTrailing.constant = clearButton.isHidden ? 0 : -(EquinoxDesign.toolbarButtonSize + EquinoxDesign.spacingXS)
    }
}

@MainActor
final class ShortcutCaptureButton: NSButton {
    var currentShortcut: KeyboardShortcuts.Shortcut?
    var onCommit: (KeyboardShortcuts.Shortcut?) -> Void = { _ in }
    var onFeedback: (ShortcutRecorderFeedback) -> Void = { _ in }

    private var eventMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?
    private var wasKeyboardShortcutsEnabled = true
    private var feedback: ShortcutRecorderFeedback = .idle {
        didSet {
            if oldValue != feedback { onFeedback(feedback) }
        }
    }
    var isRecording: Bool { feedback != .idle }

    private static let functionKeyCodes: Set<UInt16> = Set([
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ].compactMap { UInt16(exactly: $0) })

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(beginRecording)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopCapture() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { startCaptureIfNeeded() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { stopCapture() }
        return resigned
    }

    @objc private func beginRecording() {
        if window?.makeFirstResponder(self) == true {
            // Resigning key stops capture but can leave this button first responder.
            startCaptureIfNeeded()
        }
    }

    private func startCaptureIfNeeded() {
        guard !isRecording else { return }
        wasKeyboardShortcutsEnabled = KeyboardShortcuts.isEnabled
        KeyboardShortcuts.isEnabled = false
        title = String(localized: "Press shortcut…", bundle: .equinox, comment: "Shortcut recorder recording state")
        feedback = .recording

        if let window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopCapture() }
            }
        }

        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, self.isRecording else { return event }
            if event.type == .keyDown {
                self.handleKeyEvent(event)
                return nil
            }

            let localPoint = self.convert(event.locationInWindow, from: nil)
            if !self.bounds.insetBy(dx: -3, dy: -3).contains(localPoint) {
                self.window?.makeFirstResponder(nil)
            }
            return event
        }
    }

    private func stopCapture() {
        guard isRecording else { return }
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        KeyboardShortcuts.isEnabled = wasKeyboardShortcutsEnabled
        title = currentShortcut?.description ?? String(localized: "Record Shortcut", bundle: .equinox, comment: "Shortcut recorder empty state")
        feedback = .idle
    }

    @objc func clearShortcut() {
        currentShortcut = nil
        onCommit(nil)
        if isRecording { window?.makeFirstResponder(nil) }
    }

    func handleKeyEvent(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let hasPrimaryModifier = !modifiers.intersection([.command, .control, .option]).isEmpty

        if modifiers.isEmpty, event.keyCode == UInt16(kVK_Escape) {
            window?.makeFirstResponder(nil)
            return
        }
        if !hasPrimaryModifier, event.keyCode == UInt16(kVK_Tab) {
            stopCapture()
            if modifiers.contains(.shift) {
                window?.selectPreviousKeyView(self)
            } else {
                window?.selectNextKeyView(self)
            }
            return
        }
        if modifiers.isEmpty,
           event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
            clearShortcut()
            return
        }

        guard hasPrimaryModifier || Self.functionKeyCodes.contains(event.keyCode),
              let shortcut = KeyboardShortcuts.Shortcut(event: event) else {
            reject(String(localized: "Use Command, Control, or Option with a key, or choose a function key.", bundle: .equinox, comment: "Shortcut recorder validation"))
            return
        }
        guard !shortcut.isTakenBySystem else {
            reject(String(localized: "This shortcut is already used by macOS.", bundle: .equinox, comment: "Shortcut recorder validation"))
            return
        }
        if shortcut != currentShortcut,
           let command = ShortcutReference.commandTitle(for: shortcut, commandCharacter: event.characters(byApplyingModifiers: .command))
                ?? matchingMenuItem(for: shortcut, in: NSApp.mainMenu)?.title {
            reject(
                String(
                    format: String(localized: "This shortcut is already used by “%@”.", bundle: .equinox, comment: "Shortcut recorder menu conflict"),
                    command
                )
            )
            return
        }

        currentShortcut = shortcut
        onCommit(shortcut)
        window?.makeFirstResponder(nil)
    }

    private func reject(_ message: String) {
        NSSound.beep()
        feedback = .invalid(message)
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func matchingMenuItem(
        for shortcut: KeyboardShortcuts.Shortcut,
        in menu: NSMenu?
    ) -> NSMenuItem? {
        guard let menu, let keyEquivalent = shortcut.nsMenuItemKeyEquivalent else { return nil }
        let relevantModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        for item in menu.items {
            if item.keyEquivalent.lowercased() == keyEquivalent.lowercased(),
               item.keyEquivalentModifierMask.intersection(relevantModifiers) ==
                    shortcut.modifiers.intersection(relevantModifiers) {
                return item
            }
            if let match = matchingMenuItem(for: shortcut, in: item.submenu) {
                return match
            }
        }
        return nil
    }
}
