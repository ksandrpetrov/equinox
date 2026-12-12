import AppKit
import KeyboardShortcuts
import SwiftUI

@MainActor
final class StatusItemController: NSObject {
    private let appState: AppState
    private var statusItem: NSStatusItem!
    private let panelController: PanelWindowController
    private let dismissMonitor = PanelDismissMonitor()
    private var refreshScheduler: PeriodicRefreshScheduler?

    private var statusItemMoveWorkItem: DispatchWorkItem?
    private var shortcutEventsTask: Task<Void, Never>?
    private var notificationObservers: [NSObjectProtocol] = []
    private var systemNotificationCenter: NotificationCenter?
    private var workspaceNotificationCenter: NotificationCenter?
    private var iconDateFormatter = DateFormatter()
    private var iconRenderer = MenuBarIconRenderer()

    init(appState: AppState) {
        self.appState = appState
        self.panelController = PanelWindowController(appState: appState)
        super.init()
        panelController.onDismissRequested = { [weak self] in
            self?.hidePanel()
        }
        resetIconDateFormatter()
    }

    func setup() {
        appState.panel.onPinStateChanged = { [weak self] in
            self?.applyPinState()
        }
        appState.panel.onModalSheetDismissed = { [weak self] in
            self?.retainPanelFocusAfterModalDismiss()
        }
        appState.onRequestPresentPanel = { [weak self] in
            self?.presentPanel()
        }
        notificationObservers.append(NotificationCenter.default.addObserver(
            forName: kEquinoxSizePreferenceChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSizePreferenceChanged() }
        })
        notificationObservers.append(NotificationCenter.default.addObserver(
            forName: kEquinoxMenuBarAppearanceChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.resetIconDateFormatter()
                if let button = self.statusItem?.button {
                    Self.configureAccessibility(for: button)
                }
                self.handlePeriodicRefresh()
            }
        })
        setupSystemChangeObservers()
        createStatusItem()
        startPeriodicRefresh(using: PeriodicRefreshScheduler { [weak self] in
            self?.handlePeriodicRefresh()
        })
        setupShortcut()
        setupDismissMonitoring()
        restorePinnedPanelIfNeeded()
    }

    func teardown() {
        shortcutEventsTask?.cancel()
        shortcutEventsTask = nil
        dismissMonitor.teardown()
        refreshScheduler?.stop()
        refreshScheduler = nil
        appState.events.onMeetingIndicatorChanged = {}
        statusItemMoveWorkItem?.cancel()
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        notificationObservers = []
        NotificationCenter.default.removeObserver(self)
        stopObservingSystemChanges()
        appState.preferences.isPinnedPanelVisible = appState.isPinned && isPanelActuallyVisible
        KeyboardShortcuts.disable(.togglePanel)
    }

    private func restorePinnedPanelIfNeeded() {
        guard appState.isPinned,
              appState.preferences.isPinnedPanelVisible else { return }
        DispatchQueue.main.async { [weak self] in
            self?.showPanel()
        }
    }

    private func createStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "equinoxStatusItem"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        if let button = statusItem.button {
            Self.configureAccessibility(for: button)
        }

        updateMenuBarIcon()

        NotificationCenter.default.addObserver(
            self, selector: #selector(statusItemMoved),
            name: NSWindow.didMoveNotification,
            object: statusItem.button?.window
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(statusItemMoved),
            name: NSWindow.didResizeNotification,
            object: statusItem.button?.window
        )
    }

    static func configureAccessibility(for button: NSButton) {
        let help = String(
            localized: "Click to show or hide Equinox. Right-click for Settings and Quit.",
            bundle: .equinox, comment: "Menu bar status item accessibility help and tooltip"
        )
        button.setAccessibilityLabel(
            String(localized: "Equinox calendar", bundle: .equinox, comment: "Menu bar status item accessibility label")
        )
        button.setAccessibilityHelp(help)
        button.toolTip = help
    }

    @objc private func statusItemClicked() {
        // AppKit clears the pressed highlight after dispatching the button action.
        defer {
            DispatchQueue.main.async { [weak self] in self?.updateStatusItemHighlight() }
        }
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showStatusMenu()
            return
        }
        togglePanel()
    }

    private func showStatusMenu() {
        guard let button = statusItem.button else { return }
        statusItem.menu = makeStatusMenu()
        // Keep the normal left-click action once native menu tracking finishes.
        defer { statusItem.menu = nil }
        button.performClick(nil)
    }

    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        let preferences = NSMenuItem(
            title: String(localized: "Settings…", bundle: .equinox, comment: "Open the settings window"),
            action: #selector(openSettings), keyEquivalent: ","
        )
        preferences.target = self
        menu.addItem(preferences)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: String(localized: "Quit Equinox", bundle: .equinox, comment: ""),
            action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        )
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    @objc private func openSettings() {
        SettingsActivationHandler.openSettings(appState: appState)
    }

    private var isPanelActuallyVisible: Bool {
        panelController.isVisible
    }

    private var statusItemScreenFrame: NSRect? {
        statusItem.button?.window?.frame
    }

    func applyPinState() {
        panelController.applyPinState(isPinned: appState.isPinned, statusItem: statusItem)
        if !appState.isPinned, isPanelActuallyVisible {
            NSApp.activate()
            panelController.window?.makeKeyAndOrderFront(nil)
        }
        updatePanelPresentation()
    }

    private func togglePanel() {
        if isPanelActuallyVisible {
            guard !panelController.hasAttachedSheet else {
                panelController.window?.makeKeyAndOrderFront(nil)
                return
            }
            hidePanel()
        } else {
            if !appState.panel.isModalSheetPresented {
                appState.goToToday()
            }
            showPanel()
        }
    }

    private func showPanel() {
        panelController.show(statusItem: statusItem, isPinned: appState.isPinned)
        handlePeriodicRefresh()
        updatePanelPresentation()
    }

    private func presentPanel() {
        guard let window = panelController.window, window.isVisible else {
            showPanel()
            return
        }
        (window.attachedSheet ?? window).makeKeyAndOrderFront(nil)
    }

    private func hidePanel() {
        panelController.hide()
        handlePeriodicRefresh()
        updatePanelPresentation()
    }

    @objc private func statusItemMoved() {
        statusItemMoveWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.panelController.repositionUnderStatusItem(self.statusItem)
        }
        statusItemMoveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
    }

    private func handleSizePreferenceChanged() {
        panelController.handleSizePreferenceChanged(statusItem: statusItem)
    }

    func setupSystemChangeObservers(
        notificationCenter: NotificationCenter = .default,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        guard systemNotificationCenter == nil else { return }
        self.systemNotificationCenter = notificationCenter
        self.workspaceNotificationCenter = workspaceNotificationCenter
        workspaceNotificationCenter.addObserver(
            self,
            selector: #selector(significantTimeChanged),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(significantTimeChanged),
            name: Notification.Name.NSSystemClockDidChange,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(significantTimeChanged),
            name: Notification.Name.NSSystemTimeZoneDidChange,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(calendarDayChanged),
            name: Notification.Name.NSCalendarDayChanged,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(localeChanged),
            name: NSLocale.currentLocaleDidChangeNotification,
            object: nil
        )
    }

    func stopObservingSystemChanges() {
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange,
                     .NSCalendarDayChanged, NSLocale.currentLocaleDidChangeNotification] {
            systemNotificationCenter?.removeObserver(self, name: name, object: nil)
        }
        workspaceNotificationCenter?.removeObserver(self, name: NSWorkspace.didWakeNotification, object: nil)
        systemNotificationCenter = nil
        workspaceNotificationCenter = nil
    }

    // The timer and Foundation can announce the same midnight in either order.
    @objc nonisolated private func calendarDayChanged() {
        Task { @MainActor [weak self] in self?.handlePeriodicRefresh() }
    }

    // System notifications can arrive off the main thread.
    @objc nonisolated private func significantTimeChanged() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshScheduler?.stop()
            self.appState.events.refreshAfterSignificantTimeChange()
        }
    }

    @objc nonisolated private func localeChanged() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            EquinoxFormatters.invalidateCache()
            self.resetIconDateFormatter()
            self.appState.events.refreshTodayAndMeetingIndicator()
        }
    }

    private func resetIconDateFormatter() {
        iconDateFormatter = DateFormatter()
        iconDateFormatter.locale = EquinoxFormatters.appLocale
        iconDateFormatter.timeZone = .autoupdatingCurrent
    }

    func updateMenuBarIcon() {
        let prefs = appState.preferences
        guard let button = statusItem?.button else { return }
        let clockIsVisible = !(prefs.clockFormat?.isEmpty ?? true)
        let scale = button.window?.screen?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? 2

        let image = iconRenderer.statusImage(prefs: prefs, calendar: appState.calendar, today: appState.events.todayDate,
                                             meetingIsDue: appState.events.shouldShowMeetingIndicator,
                                             clockIsVisible: clockIsVisible, scale: scale)
        if button.image !== image { button.image = image }
        button.imagePosition = image == nil ? .noImage : (clockIsVisible ? .imageLeading : .imageOnly)

        var value = EquinoxFormatters.fullDate(appState.events.todayDate)
        if let format = prefs.clockFormat, clockIsVisible {
            iconDateFormatter.dateFormat = format
            let clock = iconDateFormatter.string(from: Date())
            button.title = image == nil ? clock : " " + clock
            button.font = NSFont.monospacedDigitSystemFont(ofSize: MenuBarDesign.clockFontSize, weight: .medium)
            value += ", " + clock
        } else {
            button.title = ""
        }

        if prefs.showMeetingIndicator && appState.events.shouldShowMeetingIndicator {
            value += ", " + String(localized: "Online meeting now or soon", bundle: .equinox,
                                   comment: "Meaning of the camera in the menu bar")
        }
        button.setAccessibilityValue(value)
    }

    func startPeriodicRefresh(using scheduler: PeriodicRefreshScheduler) {
        refreshScheduler = scheduler
        appState.events.onMeetingIndicatorChanged = { [weak self] in
            self?.updateRefreshCadence()
            self?.updateMenuBarIcon()
        }
        handlePeriodicRefresh()
    }

    private func updateRefreshCadence() {
        let panelIsVisible = appState.panel.isPanelVisible
        let showsIndicator = appState.preferences.showMeetingIndicator
        let cadence = PeriodicRefreshScheduler.Cadence(panelIsVisible: panelIsVisible,
            clockFormat: appState.preferences.clockFormat, showsMeetingIndicator: showsIndicator)
        let nextEvent = panelIsVisible || showsIndicator ? MeetingIndicator.nextRefreshBeforeMidnight(
            eventsByDate: appState.events.eventsByDate, now: appState.events.currentTime,
            calendar: appState.calendar, panelIsVisible: panelIsVisible
        ) : nil
        refreshScheduler?.start(every: cadence, nextEvent: nextEvent)
    }

    private func handlePeriodicRefresh() {
        appState.events.refreshTodayAndMeetingIndicator()
    }

    private func setupShortcut() {
        shortcutEventsTask = Task { [weak self] in
            for await event in KeyboardShortcuts.events(for: .togglePanel) where event == .keyUp {
                await MainActor.run { [weak self] in
                    self?.togglePanel()
                }
            }
        }
    }

    private func setupDismissMonitoring() {
        dismissMonitor.install { [weak self] in
            self?.handleAppResignActive()
        }
    }

    private func updateStatusItemHighlight() {
        // A pinned panel is independent of the menu bar and can stay open indefinitely.
        let selected = isPanelActuallyVisible && !appState.isPinned
        statusItem.button?.state = selected ? .on : .off
        statusItem.button?.highlight(selected)
    }

    private func updatePanelPresentation() {
        updateStatusItemHighlight()
        dismissMonitor.updateMonitoring(
            isPinned: appState.isPinned,
            isPanelVisible: isPanelActuallyVisible,
            isModalSheetPresented: { [weak self] in self?.panelController.hasAttachedSheet ?? false },
            isEquinoxWindow: { [weak self] window in
                guard let self else { return false }
                return self.panelController.isEquinoxCalendarWindow(window, statusItem: self.statusItem)
            },
            statusItemFrame: { [weak self] in
                self?.statusItemScreenFrame
            },
            onOutsideClick: { [weak self] in
                self?.handleOutsideClick()
            }
        )
    }

    private func retainPanelFocusAfterModalDismiss() {
        panelController.retainFocusAfterModalDismiss(isPinned: appState.isPinned)
    }

    private func handleAppResignActive() {
        guard !appState.isPinned else { return }
        guard isPanelActuallyVisible else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard !self.appState.isPinned, self.isPanelActuallyVisible else { return }
            if self.panelController.hasAttachedSheet { return }
            if self.dismissMonitor.isStatusItemClickInProgress { return }
            guard !NSApp.isActive else { return }
            self.hidePanel()
        }
    }

    private func handleOutsideClick() {
        guard !appState.isPinned else { return }
        guard isPanelActuallyVisible else { return }
        hidePanel()
    }
}
