import AppKit
import SwiftUI

public final class AppDelegate: NSObject, NSApplicationDelegate {
    var appState: AppState!
    private var statusItemController: StatusItemController?
    private var pendingOpenURLs: [URL] = []

    public func applicationWillFinishLaunching(_ notification: Notification) {
        PreferencesStore.shared.applyTheme()
        SettingsActivationHandler.install()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        appState = AppState()
        statusItemController = StatusItemController(appState: appState)
        statusItemController?.setup()
        application(NSApp, open: pendingOpenURLs)
        pendingOpenURLs.removeAll()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        statusItemController?.teardown()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        guard let appState, !appState.panel.isPanelVisible, let presentPanel = appState.onRequestPresentPanel else { return true }
        // Leave Settings to AppKit. A status item's backing window cannot serve a Finder reopen.
        if sender.windows.contains(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) { return true }
        presentPanel()
        return false
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        guard let appState else { return }
        Task { @MainActor in
            await appState.waitForInitialization()
            await appState.refreshCalendarAccessStatus()
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        guard let appState else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        // The panel has one selection. An unrelated or invalid URL must not mask a valid one.
        for url in urls.reversed() where url.scheme?.lowercased() == "equinox" && url.host?.lowercased() == "date" {
            let path = url.pathComponents
            guard path.count == 2 else { continue }
            if appState.navigateToDeepLinkDateString(path[1]) { return }
        }
    }

}
