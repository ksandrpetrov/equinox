import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
import ServiceManagement
import SwiftUI
import XCTest
@testable import EquinoxKit

@MainActor
final class SurfaceLayoutTests: XCTestCase {
    func testSolidAndExplicitlyReducedTransparencySurfacesRenderOpaqueInBothThemes() async throws {
        let cases: [(style: EquinoxKit.BackgroundStyle, localOverride: Bool)] = [
            (.solid, false), (.glass, true),
        ]
        for scheme in [ColorScheme.light, .dark] {
            for testCase in cases {
                let content = HStack(spacing: 0) {
                    EquinoxSurface(style: testCase.style, cornerRadius: 0, showsBorder: false,
                                   reduceTransparency: testCase.localOverride)
                        .frame(width: 32, height: 32)
                    EquinoxDesign.ColorToken.surfacePrimary.frame(width: 32, height: 32)
                }
                .background(Color(red: 1, green: 0, blue: 1))
                .environment(\.colorScheme, scheme)
                let view = NSHostingView(rootView: content)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 64, height: 32),
                                      styleMask: [.borderless], backing: .buffered, defer: true)
                window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                window.contentView = view
                defer { window.contentView = nil }
                view.layoutSubtreeIfNeeded()
                await Task.yield()
                view.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let actual = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
                let opaque = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * 3 / 4, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
                let diagnostic = "\(scheme), \(testCase)"
                XCTAssertEqual(actual.redComponent, opaque.redComponent, accuracy: 2 / 255, diagnostic)
                XCTAssertEqual(actual.greenComponent, opaque.greenComponent, accuracy: 2 / 255, diagnostic)
                XCTAssertEqual(actual.blueComponent, opaque.blueComponent, accuracy: 2 / 255, diagnostic)
                XCTAssertGreaterThan(actual.alphaComponent, 0.99, diagnostic)
            }
        }
    }

    func testSettingsOpeningReusesItsWindowAndForwardsTheRequestedTab() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        var hidden = try XCTUnwrap(CalendarTestContext.workCalendarEntries.first?.calendar)
        hidden.isSelected = false
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: [.calendar(hidden)],
                                            hasSelectedCalendars: false)
        }
        await context.finishInitialization()
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let application = NSApplication.shared
        let originalPolicy = application.activationPolicy()
        let existingWindows = Set(application.windows.map(ObjectIdentifier.init))
        let identifier = NSUserInterfaceItemIdentifier("equinoxSettingsWindow")
        let unrelated = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        unrelated.identifier = NSUserInterfaceItemIdentifier("unrelated-settings-test-window")
        unrelated.isReleasedWhenClosed = false
        defer {
            for window in application.windows where window.identifier == identifier
                && !existingWindows.contains(ObjectIdentifier(window)) {
                window.identifier = nil
                window.contentViewController = nil
                window.close()
            }
            unrelated.close()
            application.setActivationPolicy(originalPolicy)
        }
        XCTAssertFalse(application.windows.contains { $0.identifier == identifier })
        application.setActivationPolicy(.accessory)
        XCTAssertEqual(application.activationPolicy(), .accessory)

        // Keep opening and reopening in one MainActor turn so desktop focus changes
        // cannot interleave with the visibility contract being checked.
        SettingsActivationHandler.openSettings(appState: context.appState, initialTab: .appearance)
        let settings = application.windows.filter { $0.identifier == identifier }
        XCTAssertEqual(settings.count, 1)
        let window = try XCTUnwrap(settings.first)
        XCTAssertEqual(application.activationPolicy(), .regular)
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(unrelated.isVisible)
        XCTAssertEqual(context.appState.panel.settingsTab, .appearance)
        XCTAssertEqual(window.title, String(localized: "Appearance", bundle: .equinox))
        let content = try XCTUnwrap(window.contentView)
        XCTAssertEqual(content.bounds.width, SettingsDesign.windowMinWidth, accuracy: 1)
        XCTAssertEqual(content.bounds.height, SettingsDesign.windowMinHeight, accuracy: 1)
        // AppKit owns the screen-dependent placement, including its vertical offset.
        // Compare the resulting geometry with an independent, hidden reference window.
        unrelated.setFrame(window.frame, display: false)
        unrelated.center()
        XCTAssertEqual(window.frame.minX, unrelated.frame.minX, accuracy: 1)
        XCTAssertEqual(window.frame.minY, unrelated.frame.minY, accuracy: 1)

        window.setFrameOrigin(NSPoint(x: window.frame.minX + 17, y: window.frame.minY - 23))
        let movedFrame = window.frame
        window.orderOut(nil)
        SettingsActivationHandler.openSettings(appState: context.appState, initialTab: .calendars)
        XCTAssertEqual(application.windows.filter { $0.identifier == identifier }.map(ObjectIdentifier.init),
                       [ObjectIdentifier(window)], "Reopening settings must reuse the existing window")
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(unrelated.isVisible)
        XCTAssertEqual(context.appState.panel.settingsTab, .calendars)
        XCTAssertEqual(window.frame, movedFrame, "Reopening settings must preserve the user's window position")
        try await waitUntil("The window title follows the selected settings pane") {
            window.title == String(localized: "Calendars", bundle: .equinox)
        }
        func showsCalendar() -> Bool {
            accessibilityDescendants(of: content).contains { $0.accessibilityRole?() == .checkBox }
        }
        try await waitUntil("The calendar can be selected") { showsCalendar() }
        let search = try XCTUnwrap(window.toolbar?.items.compactMap { ($0 as? NSSearchToolbarItem)?.searchField }.first)
        XCTAssertTrue(window.makeFirstResponder(search))
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        editor.insertText("absent-calendar", replacementRange: editor.selectedRange())
        try await waitUntil("The search hides the calendar") { search.stringValue == "absent-calendar" && !showsCalendar() }
        try await waitForLayout(window)
        SettingsActivationHandler.openSettings(appState: context.appState)
        try await waitForLayout(window)
        XCTAssertEqual(context.appState.panel.settingsTab, .calendars)
        XCTAssertEqual(search.stringValue, "absent-calendar", "Bringing Settings forward must preserve the ongoing search")
        SettingsActivationHandler.openSettings(appState: context.appState, initialTab: .calendars)
        try await waitUntil("Choose Calendars reopens the full list in the same window") { search.stringValue.isEmpty && showsCalendar() }

        let visible = try XCTUnwrap(accessibilityDescendants(of: content).first {
            $0.accessibilityRole?() == .radioButton && $0.accessibilityLabel?() == CalendarVisibilityFilter.visible.title
        })
        let frame = try XCTUnwrap(visible.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("The Visible filter hides the only calendar") { !showsCalendar() }
        SettingsActivationHandler.openSettings(appState: context.appState)
        try await waitForLayout(window)
        XCTAssertFalse(showsCalendar(), "Returning to the existing settings window keeps its filter")
        SettingsActivationHandler.openSettings(appState: context.appState, initialTab: .calendars)
        try await waitUntil("Choose Calendars offers the hidden calendar for selection") { showsCalendar() }
        window.close()
        SettingsActivationHandler.openSettings(appState: context.appState)
        try await waitForLayout(window)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(context.appState.panel.settingsTab, .calendars, "Reopen the last pane when no destination is specified")
        XCTAssertTrue(showsCalendar())
        XCTAssertFalse(context.store.operations.contains("select"))
    }

    func testLoginItemAwaitingApprovalCanBeCancelledAndReflectsExternalChanges() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let restore = enableManualAccessibility()
        defer { restore() }
        var status = SMAppService.Status.requiresApproval
        var requests: [Bool] = []
        let view = NSHostingView(rootView: GeneralSettingsTab(
            appState: context.appState, prefs: context.appState.preferences,
            loginStatus: { status }, setLoginEnabled: { enabled in
                requests.append(enabled)
                status = enabled ? .requiresApproval : .notRegistered
                return status
            }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        try await waitForLayout(window)
        let title = String(localized: "Open Equinox when you sign in", bundle: .equinox)
        let approval = String(localized: "Allow Equinox in System Settings → General → Login Items.", bundle: .equinox)
        func toggle() -> AnyObject? {
            accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .checkBox && $0.accessibilityLabel?() == title }
        }
        func showsApproval() -> Bool {
            accessibilityDescendants(of: view).contains {
                $0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == approval
            }
        }
        XCTAssertTrue(showsApproval(), "The pending registration must be explained on first appearance")
        XCTAssertEqual(try XCTUnwrap(toggle()).accessibilityPerformPress?(), true)
        try await waitUntil("The first toggle reached the login service") { !requests.isEmpty }
        XCTAssertEqual(requests, [false], "Toggling a pending registration must withdraw it")
        guard requests == [false] else { return }
        try await waitUntil("Withdrawing the registration removes its guidance") { !showsApproval() }
        XCTAssertEqual(try XCTUnwrap(toggle()).accessibilityPerformPress?(), true)
        try await waitUntil("Registering again shows the pending approval") { requests == [false, true] && showsApproval() }
        status = .enabled
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApplication.shared)
        try await waitUntil("External approval updates the open settings pane") { !showsApproval() }
        XCTAssertEqual(try XCTUnwrap(toggle()).accessibilityPerformPress?(), true)
        try await waitUntil("The approved registration can be switched off") { requests == [false, true, false] }
    }

    func testFilteredResetReportsLoginFailureInTheActiveLanguageUntilSuccessfulRetry() async throws {
        let previousLanguage = EquinoxLocalization.shared.language
        let previousAppearance = NSApp.appearance
        defer { EquinoxLocalization.shared.select(previousLanguage); NSApp.appearance = previousAppearance }
        let suite = "equinox.filtered-reset.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter(), localization: .shared)
        var attempts = 0
        let reason = "Login service unavailable"
        let state = AppState(calendar: .equinoxGregorian(), calendarStore: StubCalendarEventStore(), preferences: prefs,
                             resetShortcuts: {}, disableLaunchAtLogin: {
            attempts += 1
            if attempts == 1 { throw NSError(domain: "LoginItemTest", code: 1, userInfo: [NSLocalizedDescriptionKey: reason]) }
        })
        await state.waitForInitialization()
        prefs.language = .russian
        prefs.showsAgenda = false
        let restore = enableManualAccessibility()
        defer { restore() }
        let view = NSHostingView(rootView: GeneralSettingsTab(searchText: "Сброс", appState: state, prefs: prefs,
                                                              loginStatus: { .enabled }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        func press(_ label: String, in owner: NSView) throws {
            let button = try XCTUnwrap(accessibilityDescendants(of: owner).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
            }, label)
            XCTAssertEqual(button.accessibilityPerformPress?(), true)
        }
        func reset() async throws {
            try await waitForLayout(window)
            try press(String(localized: "Reset All Settings to Defaults", bundle: .equinox), in: view)
            try await waitUntil("Reset confirmation opened") { window.attachedSheet != nil }
            let sheet = try XCTUnwrap(window.attachedSheet)
            try await waitForLayout(sheet)
            try assertNoDestructiveDefault(in: sheet)
            try press(String(localized: "Reset", bundle: .equinox), in: try XCTUnwrap(sheet.contentView))
            try await waitUntil("Reset confirmation closed") { window.attachedSheet == nil }
            try await waitForLayout(window)
        }
        func errors() -> [String] {
            accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == .staticText }
                .compactMap { $0.accessibilityValue?() as String? }.filter { $0.contains(reason) }
        }

        try await reset()
        XCTAssertEqual(attempts, 1)
        XCTAssertTrue(prefs.showsAgenda)
        for language in [AppLanguage.english, .russian] {
            prefs.language = language
            try await waitForLayout(window)
            let message = String(format: String(localized: "Could not update Launch at Login: %@", bundle: .equinox), reason)
            XCTAssertEqual(errors(), [message])
        }
        try await reset()
        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(errors().isEmpty)
    }

    func testEarlyLaunchAppliesThemeAndInstallsSettingsCloseHandling() async throws {
        let application = NSApplication.shared
        let originalAppearance = application.appearance
        let originalPolicy = application.activationPolicy()
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer {
            window.identifier = nil
            window.close()
            application.appearance = originalAppearance
            application.setActivationPolicy(originalPolicy)
        }

        let expectedAppearance: NSAppearance.Name?
        switch ThemePreference(rawValue: PreferencesStore.shared.themePreference) ?? .system {
        case .light: expectedAppearance = .aqua
        case .dark: expectedAppearance = .darkAqua
        case .system: expectedAppearance = nil
        }
        application.appearance = NSAppearance(named: expectedAppearance == .aqua ? .darkAqua : .aqua)
        let delegate = AppDelegate()
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification,
                                                             object: application))
        XCTAssertEqual(application.appearance?.name, expectedAppearance)

        application.setActivationPolicy(.regular)
        XCTAssertEqual(application.activationPolicy(), .regular)
        window.identifier = NSUserInterfaceItemIdentifier("unrelated-graphics-window")
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        XCTAssertEqual(application.activationPolicy(), .regular, "Closing another window must not hide the app")
        window.identifier = NSUserInterfaceItemIdentifier("equinoxSettingsWindow")
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        try await waitUntil("Settings close restores accessory policy") {
            application.activationPolicy() == .accessory
        }
    }

    func testDenseHostedAgendaReleasesViewsAndApplicationState() async throws {
        var released: [@MainActor () -> Bool] = []
        for count in [100, 1_000, 10_000] {
            for repetition in 0..<3 {
                released.append(try await hostDenseAgenda(count: count, repetition: repetition))
            }
        }
        // SwiftUI cancels view tasks and relinquishes its graph on subsequent turns.
        try await waitUntil("Hosted surfaces released") { released.allSatisfy { $0() } }
        XCTAssertTrue(released.allSatisfy { $0() }, "Closed hosted surfaces must release their view and AppState")
    }

    private func hostDenseAgenda(count: Int, repetition: Int) async throws -> @MainActor () -> Bool {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let start = day.date(in: state.calendar)
        let events = (0..<count).map { index in
            context.event(start: start.addingTimeInterval(Double(index)), title: "QA \(index) — длинное название 📅")
        }
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [day: events]) }
        await context.finishInitialization()
        let view = NSHostingView(rootView: MainPanelView(appState: state))
        let width = SizeMetrics.metrics(for: .medium).panelWidth
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 750),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        let clock = ContinuousClock()
        let began = clock.now
        view.layoutSubtreeIfNeeded()
        await Task.yield()
        view.layoutSubtreeIfNeeded()
        let elapsed = began.duration(to: clock.now)
        XCTAssertEqual(state.events.events(for: day).count, count)
        XCTAssertLessThanOrEqual(view.fittingSize.width, width + 1)
        XCTAssertTrue(view.fittingSize.height.isFinite)
        let evidence = XCTAttachment(string: "Hosted \(count) events, repetition \(repetition): initial layout \(elapsed)")
        evidence.name = "hosted-load-\(count)-\(repetition)"
        evidence.lifetime = .keepAlways
        add(evidence)
        window.contentView = nil
        return { [weak view, weak state] in view == nil && state == nil }
    }

    func testOpenEventInspectorRelocalizesItsLinkErrorWithoutAnotherAction() async throws {
        let previousLanguage = EquinoxLocalization.shared.language
        defer { EquinoxLocalization.shared.select(previousLanguage) }
        let context = try CalendarTestContext(localization: .shared)
        defer { context.cleanUp() }
        let state = context.appState
        let prefs = state.preferences
        prefs.language = .english
        // An imported event can contain a relative document URL without a base.
        let document = try XCTUnwrap(URL(string: "conference-agenda.pdf"))
        let event = context.event(start: context.now, url: document, joinURL: nil)
        let day = state.events.todayDate
        context.showWorkEvents([event], on: day)
        await context.finishInitialization()
        state.presentEventDetails(event)
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: MainPanelView(appState: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth + metrics.panelWidth, height: 650),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        try await waitForLayout(window)
        let link = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .link && $0.accessibilityLabel?()?.contains(document.absoluteString) == true
        })
        _ = link.accessibilityPerformPress?()
        func shows(_ message: String) -> Bool {
            accessibilityDescendants(of: view).contains {
                $0.accessibilityLabel?() == message || $0.accessibilityValue?() as String? == message
            }
        }
        let english = String(localized: "Could not open the link.", bundle: .equinox)
        try await waitUntil("An unavailable event link shows its error") { shows(english) }
        prefs.language = .russian
        try await waitForLayout(window)
        XCTAssertTrue(shows(String(localized: "Could not open the link.", bundle: .equinox)), "The existing banner must follow the app language")
        XCTAssertFalse(shows(english))
        let russian = String(localized: "Could not open the link.", bundle: .equinox)
        let renamed = context.event(start: context.now, title: "Revised meeting", notes: "Bring a notebook", url: document, joinURL: nil)
        context.showWorkEvents([renamed], on: day)
        await state.refreshCalendarAccessStatus()
        try await waitForLayout(window)
        XCTAssertTrue(shows(russian), "The failed link is still part of the renamed event")
        let updated = context.event(start: context.now, title: renamed.title, notes: renamed.notes, joinURL: nil)
        context.showWorkEvents([updated], on: day)
        await state.refreshCalendarAccessStatus()
        try await waitForLayout(window)
        XCTAssertEqual(state.panel.eventInDetailDrawer, updated)
        XCTAssertFalse(shows(russian), "Removing the failed link in Calendar must clear its error in the open inspector")
    }

    func testMeetingCopyMenuUsesTheCurrentInvitationAndLeavesTheClipboardAloneAfterRemoval() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let oldLink = try XCTUnwrap(URL(string: "https://meet.google.com/abc-defg-hij"))
        let newLink = try XCTUnwrap(URL(string: "https://zoom.us/j/987?pwd=updated"))
        let original = context.event(start: context.now, joinURL: oldLink)
        var revised = context.event(start: context.now, joinURL: URL(string: "zoommtg://zoom.us/join?confno=987"))
        revised.sourceJoinURL = newLink
        context.showWorkEvents([original], on: day)
        await context.finishInitialization()
        state.presentEventDetails(original)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        func inspector(_ event: DayEvent) -> EventDetailView {
            EventDetailView(appState: state, event: event, metrics: metrics, pasteboard: pasteboard)
        }
        let view = NSHostingView(rootView: inspector(original))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 650),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        let copyTitle = String(localized: "Copy Meeting Link", bundle: .equinox)
        func copyFromMenu(after update: () async throws -> Void) async throws {
            let menu = try await eventActions(in: view, window: window)
            let item = try XCTUnwrap(menu.items.firstIndex { $0.title == copyTitle })
            try await update()
            menu.performActionForItem(at: item)
            try await waitForLayout(window)
        }
        try await copyFromMenu {
            context.showWorkEvents([revised], on: day)
            await state.refreshCalendarAccessStatus()
            XCTAssertEqual(state.panel.eventInDetailDrawer, revised)
        }
        XCTAssertEqual(pasteboard.string(forType: .string), newLink.absoluteString)
        // The retained menu can be invoked after the data refresh but before SwiftUI redraws the inspector.
        view.rootView = inspector(revised)
        let marker = "A later clipboard entry"
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString(marker, forType: .string))
        let revision = pasteboard.changeCount
        try await copyFromMenu {
            let removedLink = context.event(start: context.now, joinURL: nil)
            context.showWorkEvents([removedLink], on: day)
            await state.refreshCalendarAccessStatus()
            XCTAssertEqual(state.panel.eventInDetailDrawer, removedLink)
        }
        XCTAssertEqual(pasteboard.changeCount, revision)
        XCTAssertEqual(pasteboard.string(forType: .string), marker)

        let nextOccurrence = context.event(start: context.now.addingTimeInterval(3600), joinURL: oldLink)
        context.showWorkEvents([revised, nextOccurrence], on: day)
        await state.refreshCalendarAccessStatus()
        view.rootView = inspector(try XCTUnwrap(state.panel.eventInDetailDrawer))
        try await copyFromMenu {
            state.presentEventDetails(nextOccurrence)
            XCTAssertEqual(state.panel.eventInDetailDrawer, nextOccurrence)
            view.rootView = inspector(nextOccurrence)
        }
        XCTAssertEqual(pasteboard.changeCount, revision, "An old menu cannot copy from another occurrence of the series")
        try await copyFromMenu {
            context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .denied) }
            await state.refreshCalendarAccessStatus()
            XCTAssertNil(state.panel.eventInDetailDrawer)
        }
        XCTAssertEqual(pasteboard.changeCount, revision, "Revoking access also invalidates the open menu")
    }

    func testOpenVenueAndDocumentMenusFollowTheSelectedOccurrencesUpdatedMaterials() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let first = context.event(start: context.now, location: "Hall A", url: URL(string: "https://example.test/old"), joinURL: nil)
        let next = context.event(start: context.now, location: "Hall B", url: URL(string: "https://example.test/revised"), joinURL: nil)
        context.showWorkEvents([first], on: day)
        await context.finishInitialization()
        state.presentEventDetails(first)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        func inspector(_ event: DayEvent) -> EventDetailView {
            EventDetailView(appState: state, event: event, metrics: metrics, pasteboard: pasteboard)
        }
        let view = NSHostingView(rootView: inspector(first))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 650),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        func select(_ event: DayEvent, reopening: Bool = false) async throws {
            context.showWorkEvents([event], on: day)
            await state.refreshCalendarAccessStatus()
            if reopening { state.presentEventDetails(event) }
            view.rootView = inspector(try XCTUnwrap(state.panel.eventInDetailDrawer))
            try await waitForLayout(window)
        }
        for isLocation in [true, false] {
            try await select(first, reopening: true)
            let locationTitle = String(localized: "Location", bundle: .equinox)
            let itemTitle = isLocation ? String(localized: "Copy Location", bundle: .equinox) : String(localized: "Copy Link", bundle: .equinox)
            func menuAction(for event: DayEvent) throws -> () -> Void {
                let document = try XCTUnwrap(event.url)
                let element = try XCTUnwrap(accessibilityDescendants(of: view).first {
                    if isLocation { return $0.accessibilityLabel?() == locationTitle }
                    return $0.accessibilityRole?() == .link && $0.accessibilityLabel?()?.contains(document.lastPathComponent) == true
                })
                let frame = try XCTUnwrap(element.accessibilityFrame?())
                let menu = try contextMenu(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: view, window: window)
                let index = try XCTUnwrap(menu.items.firstIndex { $0.title == itemTitle })
                return { menu.performActionForItem(at: index) }
            }
            let copy = try menuAction(for: first)
            try await select(next)
            copy()
            try await waitForLayout(window)
            let expected = isLocation ? next.location : next.url?.absoluteString
            XCTAssertEqual(pasteboard.string(forType: .string), expected, itemTitle)
            let lateCopy = try menuAction(for: next)
            try await select(context.event(start: context.now, joinURL: nil))
            let change = pasteboard.changeCount
            lateCopy()
            try await waitForLayout(window)
            XCTAssertEqual(pasteboard.changeCount, change, itemTitle)

            var unidentified = first
            unidentified.originalOccurrenceDate = nil
            try await select(unidentified, reopening: true)
            let copyAfterRightsChange = try menuAction(for: unidentified)
            try await select(unidentified.withCalendarWriteAccess(false))
            XCTAssertFalse(try XCTUnwrap(state.panel.eventInDetailDrawer).allowsContentModifications)
            copyAfterRightsChange()
            try await waitForLayout(window)
            XCTAssertEqual(pasteboard.string(forType: .string), isLocation ? first.location : first.url?.absoluteString, itemTitle)

            let staleCopy = try menuAction(for: unidentified)
            var replacement = next
            replacement.originalOccurrenceDate = nil
            context.store.readSnapshot = {
                StubCalendarEventStore.snapshot(status: .authorized, events: [day: [replacement]],
                                                calendarEntries: CalendarTestContext.workCalendarEntries,
                                                fetchedDayJulians: IndexSet(integer: day.julian))
            }
            await state.refreshCalendarAccessStatus()
            XCTAssertNil(state.panel.eventInDetailDrawer)
            let revision = pasteboard.changeCount
            staleCopy()
            try await waitForLayout(window)
            XCTAssertEqual(pasteboard.changeCount, revision, itemTitle)
        }
    }

    func testMeetingInvitationCanBeCopiedDirectlyFromReadOnlyInspector() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let invitation = try XCTUnwrap(URL(string: "https://zoom.us/j/123?pwd=sample#invite"))
        let metrics = SizeMetrics.metrics(for: .small)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        func inspector(joinURL: URL?, source: URL? = nil) -> EventDetailView {
            var event = context.event(start: context.now, joinURL: joinURL, allowsContentModifications: false)
            event.sourceJoinURL = source
            context.appState.panel.selectedEvent = event
            context.appState.panel.isEventDetailPresented = true
            return EventDetailView(appState: context.appState, event: event, metrics: metrics, pasteboard: pasteboard)
        }
        let view = NSHostingView(rootView: inspector(joinURL: URL(string: "zoommtg://zoom.us/join?confno=123"), source: invitation))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 600),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        let copyTitle = String(localized: "Copy Meeting Link", bundle: .equinox)
        let copied = String(localized: "Meeting link copied", bundle: .equinox)
        func copyButton() -> AnyObject? {
            accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == copyTitle }
        }
        let frame = try XCTUnwrap(copyButton()?.accessibilityFrame?())
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        XCTAssertFalse(accessibilityDescendants(of: view).contains { $0.accessibilityRole?() == .menuButton })
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("Original invitation copied with confirmation") {
            pasteboard.string(forType: .string) == invitation.absoluteString && copyButton()?.accessibilityValue?() as String? == copied
        }
        XCTAssertEqual(copyButton()?.accessibilityFrame?(), frame)

        let nextInvitation = try XCTUnwrap(URL(string: "https://meet.google.com/abc-defg-hij"))
        view.rootView = inspector(joinURL: nextInvitation)
        try await waitUntil("The new invitation starts without a confirmation", timeout: .seconds(1)) {
            guard let button = copyButton() else { return false }
            return button.accessibilityValue?() as String? != copied
        }
        XCTAssertEqual(copyButton()?.accessibilityPerformPress?(), true)
        try await waitUntil("Accessibility action copies the current link") {
            pasteboard.string(forType: .string) == nextInvitation.absoluteString && copyButton()?.accessibilityValue?() as String? == copied
        }
        try await waitUntil("Copy confirmation clears") {
            guard let button = copyButton() else { return false }
            return button.accessibilityValue?() as String? != copied
        }

        view.rootView = inspector(joinURL: nil)
        try await waitForLayout(window)
        XCTAssertNil(copyButton())
    }

    func testDelayedDeletionDoesNotDismissReplacementDrawer() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let day = state.events.todayDate
        var event = context.event(start: day.date(in: state.calendar), joinURL: URL(string: "zoommtg://zoom.us/join?confno=123"))
        let invitation = try XCTUnwrap(URL(string: "https://zoom.us/j/123"))
        event.sourceJoinURL = invitation
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [day: [event]]) }
        state.panel.selectedEvent = event
        state.panel.isEventDetailPresented = true
        let metrics = SizeMetrics.metrics(for: .medium)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let view = NSHostingView(rootView: AnyView(EventDetailView(appState: state, event: event, metrics: metrics, pasteboard: pasteboard)))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 750),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let detailText = accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == .staticText }
        func value(of label: String) -> String? {
            detailText.first { $0.accessibilityLabel?() == label }?.accessibilityValue?() as String?
        }
        XCTAssertEqual(value(of: String(localized: "Calendar", bundle: .equinox)), event.calendarTitle)
        let interval = EquinoxFormatters.eventInterval(for: event, calendar: state.calendar)
        XCTAssertTrue(value(of: String(localized: "When", bundle: .equinox))?.contains(interval) == true)
        try await chooseEventAction(String(localized: "Copy Meeting Link", bundle: .equinox), in: view, window: window)
        try await waitUntil("Copy uses the original invitation URL") {
            pasteboard.string(forType: .string) == invitation.absoluteString
        }
        let deleteTitle = String(localized: "Delete event…", bundle: .equinox)
        try await chooseEventAction(deleteTitle, in: view, window: window)
        func confirmationSheet() -> NSWindow? {
            NSApp.windows.first { $0.isSheet && $0.sheetParent === window }
        }
        try await waitUntil("Deletion confirmation belongs to the detail window") { confirmationSheet() != nil }
        let sheet = try XCTUnwrap(confirmationSheet())
        try await waitForLayout(sheet)
        try assertNoDestructiveDefault(in: sheet)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        XCTAssertTrue(sheet.performKeyEquivalent(with: escape))
        try await waitUntil("Escape dismisses only the confirmation") { confirmationSheet() == nil }
        XCTAssertTrue(state.panel.isEventDetailPresented)
        XCTAssertTrue(context.store.deletedOccurrences.isEmpty)
        try await chooseEventAction(deleteTitle, in: view, window: window)
        try await waitUntil("Deletion can be requested again after cancelling") { confirmationSheet() != nil }
        let suspended = expectation(description: "Deletion awaiting store")
        var release: CheckedContinuation<Void, Never>?
        defer { release?.resume() }
        context.store.onDelete = { _ in
            await withCheckedContinuation { release = $0; suspended.fulfill() }
        }
        let deleteSheet = try XCTUnwrap(confirmationSheet())
        try await waitForLayout(deleteSheet)
        let delete = try XCTUnwrap(accessibilityDescendants(of: try XCTUnwrap(deleteSheet.contentView)).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == String(localized: "Delete", bundle: .equinox)
        })
        XCTAssertEqual(delete.accessibilityPerformPress?(), true)
        await fulfillment(of: [suspended], timeout: 2)
        XCTAssertTrue(state.events.isDeleting(event))
        // A store change can remove the event before its own deletion finishes.
        // Once that drawer disappears, the user can start a new event.
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized) }
        await state.refreshCalendarAccessStatus()
        XCTAssertFalse(state.panel.isEventDetailPresented)
        state.panel.newEventInitialDate = day
        state.panel.isNewEventSheetPresented = true
        view.rootView = AnyView(NewEventSheet(appState: state, metrics: metrics))
        view.layoutSubtreeIfNeeded()
        let refreshed = expectation(description: "Deletion reload applied")
        state.events.onEventsSnapshotChanged = { refreshed.fulfill() }
        release?.resume()
        release = nil
        await fulfillment(of: [refreshed], timeout: 2)
        try await waitForLayout(window)
        XCTAssertTrue(state.panel.isNewEventSheetPresented, "An old deletion must not close a new draft")
        XCTAssertEqual(state.panel.newEventInitialDate, day)
    }

    /// Store assets use the shipping views and an isolated calendar store, never personal events.
    /// Run with Xcode's -testLanguage/-testRegion; scripts/capture-app-store.sh exports both locales.
    func testStoreListingScreenshots() async throws {
        let day = CalendarDate(year: 2026, monthIndex: 8, day: 29)
        let base = day.date(in: Calendar.equinoxGregorian(timeZone: .current))
        let context = try CalendarTestContext(now: base.addingTimeInterval(13 * 3600), timeZone: .current)
        defer { context.cleanUp() }
        let state = context.appState
        let isRussian = Bundle.equinox.preferredLocalizations.first == "ru"
        let language = isRussian ? "ru" : "en"
        if let requested = ProcessInfo.processInfo.environment["EQUINOX_TEST_LANGUAGE"] {
            XCTAssertEqual(language, requested, "Store screenshots must use the requested bundle localization")
        }
        func copy(_ russian: String, _ english: String) -> String { isRussian ? russian : english }
        let calendarTitle = copy("Работа", "Work")
        func event(_ offset: Int, _ hour: Int, _ title: String, meeting: Bool = false) -> DayEvent {
            let start = base.addingTimeInterval(Double(offset * 24 + hour) * 3600)
            let end = start.addingTimeInterval(3600)
            let identifier = "store-demo-\(offset)-\(hour)"
            let meetingURL = meeting ? URL(string: "https://meet.google.com/abc-defg-hij") : nil
            return DayEvent(
                id: identifier, eventIdentifier: identifier, calendarItemIdentifier: identifier,
                title: title, location: meeting ? "Google Meet" : nil,
                notes: meeting ? copy("Обсудить идеи и планы на неделю.", "Discuss ideas and plans for the week.") : nil,
                url: meetingURL, startDate: start, endDate: end, slotStartDate: start, slotEndDate: end,
                isEventAllDay: false, isSlotAllDay: false, joinURL: meetingURL,
                calendarIdentifier: "work", calendarTitle: calendarTitle,
                calendarColorRed: 0.28, calendarColorGreen: 0.48, calendarColorBlue: 0.84,
                calendarColorAlpha: 1, isRecurring: false, allowsContentModifications: true,
                participationStatus: meeting ? .accepted : nil
            )
        }
        let meeting = event(0, 14, copy("Встреча команды", "Team meeting"), meeting: true)
        let events: [CalendarDate: [DayEvent]] = [
            day: [meeting, event(0, 16, copy("Планирование проекта", "Project planning"))],
            day.addingDays(1): [event(1, 10, copy("Утренний фокус", "Morning focus")),
                                event(1, 15, copy("Обсуждение дизайна", "Design review"), meeting: true)]
        ]
        let entries: [CalendarListEntry] = [.source(copy("Мои календари", "My calendars")),
            .calendar(SelectableCalendar(id: "work", title: calendarTitle,
                sourceTitle: copy("Мои календари", "My calendars"), isSelected: true,
                colorRed: 0.28, colorGreen: 0.48, colorBlue: 0.84, colorAlpha: 1,
                allowsContentModifications: true))]
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: events, calendarEntries: entries)
        }
        await context.finishInitialization()
        state.preferences.sizePreference = SizePreference.large.rawValue
        state.preferences.backgroundStyle = BackgroundStyle.solid.rawValue
        state.preferences.showLocation = true
        state.preferences.showWeeks = true
        state.preferences.weekStartWeekday = 1
        state.preferences.agendaHeightRatio = 0.5
        state.selectDate(day)
        state.panel.isPanelVisible = true
        let metrics = SizeMetrics.metrics(for: .large)
        XCTAssertTrue(state.events.hasCalendars)
        XCTAssertEqual(state.events.eventsByDate[day]?.count, 2)

        try await captureStoreScreenshot(MainPanelView(appState: state)
            .frame(width: metrics.panelWidth).fixedSize(horizontal: false, vertical: true),
            title: copy("Месяц и встречи\nпод рукой", "Your month.\nYour next meeting."),
            subtitle: copy("Календарь и ближайшие события — в строке меню Mac.",
                           "Your calendar and upcoming events, in the Mac menu bar."),
            scheme: .light, language: language, name: "01-calendar")

        state.panel.selectedEvent = meeting
        state.panel.isEventDetailPresented = true
        try await captureStoreScreenshot(MainPanelView(appState: state)
            .frame(width: metrics.panelWidth + metrics.sheetWidth).fixedSize(horizontal: false, vertical: true),
            title: copy("Все детали.\nОдна панель.", "Every detail.\nOne panel."),
            subtitle: copy("Время, место и ссылка на встречу рядом с календарём.",
                           "Time, location, and a meeting link beside your calendar."),
            scheme: .light, language: language, name: "02-event")
        state.dismissEventDrawer()
        try await captureStoreScreenshot(MainPanelView(appState: state)
            .frame(width: metrics.panelWidth).fixedSize(horizontal: false, vertical: true),
            title: copy("Светлая\nили тёмная", "Light.\nOr dark."),
            subtitle: copy("Выберите тему, фон и удобный размер панели.",
                           "Choose your theme, background, and preferred panel size."),
            scheme: .dark, language: language, name: "03-appearance")
        XCTAssertTrue(context.store.operations.isEmpty, "Capturing assets must not mutate calendar data")
    }

    private func captureStoreScreenshot<Content: View>(
        _ content: Content, title: String, subtitle: String,
        scheme: ColorScheme, language: String, name: String
    ) async throws {
        let dark = scheme == .dark
        let captionColor = dark ? Color.white : Color(red: 0.12, green: 0.16, blue: 0.22)
        let canvas = VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                Image("AppLogo", bundle: .equinox).resizable().frame(width: 36, height: 36)
                Text(verbatim: "Equinox Calendar").font(.system(size: 20, weight: .semibold))
                Spacer()
                Text(verbatim: "macOS").font(.system(size: 16, weight: .medium)).opacity(0.55)
            }
            .foregroundStyle(captionColor)
            HStack(spacing: 40) {
                VStack(alignment: .leading, spacing: 24) {
                    Text(verbatim: title).font(.system(size: 44, weight: .semibold)).tracking(-1.4)
                    Text(verbatim: subtitle).font(.system(size: 21)).lineSpacing(6).opacity(0.7)
                }
                .frame(width: 340, alignment: .leading)
                .foregroundStyle(captionColor)
                content
                    .clipShape(RoundedRectangle(cornerRadius: EquinoxDesign.panelCornerRadius))
                    .shadow(color: .black.opacity(dark ? 0.25 : 0.12), radius: 24, y: 12)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 64).padding(.vertical, 44)
        .frame(width: 1440, height: 900)
        .background(dark ? Color(red: 0.09, green: 0.12, blue: 0.17)
                         : Color(red: 0.93, green: 0.95, blue: 0.97))
        .environment(\.colorScheme, scheme)
        .transaction { $0.disablesAnimations = true }
        let view = NSHostingView(rootView: canvas)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        defer { window.contentView = nil }
        view.frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        view.layoutSubtreeIfNeeded()
        try await waitForLayout(window)
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(view.fittingSize.width, 1440)
        XCTAssertLessThanOrEqual(view.fittingSize.height, 900)
        let rendered = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rendered)
        // AppKit needs its native bitmap format for capture. Flatten alpha only after rendering.
        let rgb = try XCTUnwrap(CGContext(data: nil, width: 2880, height: 1800,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        rgb.setFillColor(CGColor(gray: dark ? 0.1 : 0.95, alpha: 1))
        rgb.fill(CGRect(x: 0, y: 0, width: 2880, height: 1800))
        rgb.draw(try XCTUnwrap(rendered.cgImage), in: CGRect(x: 0, y: 0, width: 2880, height: 1800))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(rgb.makeImage()))
        var minimumBrightness: CGFloat = 1
        var maximumBrightness: CGFloat = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: bitmap.pixelsHigh / 64) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: bitmap.pixelsWide / 64) {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let brightness = (color.redComponent + color.greenComponent + color.blueComponent) / 3
                minimumBrightness = min(minimumBrightness, brightness)
                maximumBrightness = max(maximumBrightness, brightness)
            }
        }
        XCTAssertGreaterThan(maximumBrightness - minimumBrightness, 0.3, "Blank or uniform screenshot: \(name)")
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertFalse(bitmap.hasAlpha)
        XCTAssertGreaterThan(png.count, 50_000, "A store screenshot must contain the rendered interface")
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "store-\(language)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCollapsedDraftResumesWithItsFieldsAndBlocksReturnAfterCalendarReplacement() async throws {
        let originalLanguage = EquinoxLocalization.shared.language
        defer { EquinoxLocalization.shared.select(originalLanguage) }
        let context = try CalendarTestContext(localization: .shared)
        defer { context.cleanUp() }
        let state = context.appState
        func setAvailableCalendar(_ id: String) {
            let calendar = SelectableCalendar(id: id, title: id, sourceTitle: "QA", isSelected: true,
                                              colorRed: 0, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)
            context.store.readSnapshot = {
                StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: [.calendar(calendar)])
            }
        }
        setAvailableCalendar("work")
        await context.finishInitialization()
        state.preferences.sizePreference = SizePreference.medium.rawValue
        state.panel.isPanelVisible = true
        state.panel.isNewEventSheetPresented = true

        let metrics = SizeMetrics.metrics(for: .medium)
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.panelWidth + metrics.sheetWidth, height: 750),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        let view = draftPanel(for: state)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func key(_ chars: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws -> Bool {
            window.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)))
        }
        try await waitUntil("New title receives focus") { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let title = "Unfinished meeting"
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        disableAutomaticTextServices(in: editor)
        editor.insertText(title, replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForLayout(window)
        let selectedDate = state.events.selectedDate
        state.preferences.language = Bundle.equinox.preferredLocalizations.first == "ru" ? .english : .russian
        try await waitForLayout(window)
        XCTAssertEqual(state.events.selectedDate, selectedDate)
        XCTAssertEqual((window.firstResponder as? NSTextView)?.string, title, "Switching language must keep the active draft")
        let edge = view.convert(NSPoint(x: metrics.sheetWidth - EquinoxDesign.spacingMicro, y: view.bounds.midY), to: nil)
        try click(at: edge, in: window)
        try await waitUntil("Clicking the drawer handle collapses the form") { !state.panel.isModalSheetPresented }
        XCTAssertEqual(state.panel.collapsedNewEvent?.title, title)
        try await waitForLayout(window)
        XCTAssertTrue(try key("n", 45, .command))
        try await waitUntil("Restored title receives focus") { (window.firstResponder as? NSTextView)?.string == title }
        try await waitForLayout(window)
        let keepDraft = NSPoint(
            x: metrics.sheetWidth - ModalDesign.contentPadding - 4 * metrics.toolbarButtonSize,
            y: window.contentLayoutRect.midY - view.fittingSize.height / 2 + EquinoxDesign.panelPadding + EquinoxDesign.spacingMD
        )
        try click(at: keepDraft, in: window)
        try await waitUntil("Keep Draft collapses the form") { !state.panel.isModalSheetPresented }
        XCTAssertEqual(state.panel.collapsedNewEvent?.title, title)
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        try await waitForLayout(window)
        XCTAssertTrue(try key("n", 45, .command))
        try await waitUntil("Kept draft receives focus") { (window.firstResponder as? NSTextView)?.string == title }
        setAvailableCalendar("shared")
        await state.refreshCalendarAccessStatus()
        try await waitForLayout(window)
        XCTAssertFalse(try key("\r", 36))
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        XCTAssertTrue(state.panel.isNewEventSheetPresented)
        XCTAssertTrue(try key("\u{1b}", 53))
        XCTAssertEqual(state.panel.collapsedNewEvent?.calendarSelection, .needsSelection)
        state.presentNewEvent(on: state.events.selectedDate)
        state.dismissEventDrawer()
        XCTAssertFalse(state.panel.isModalSheetPresented)
        XCTAssertNil(state.panel.collapsedNewEvent, "Explicit cancellation must discard the collapsed draft too")
    }

    func testDayMenuResumesTheCollapsedDraftOnItsOwnDate() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics)
            .frame(width: metrics.panelWidth).fixedSize(horizontal: false, vertical: true))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        func dayMenu() throws -> NSMenu {
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            return try contextMenu(at: point, in: view, window: window)
        }

        XCTAssertEqual(try dayMenu().items.first?.title, String(localized: "New Event", bundle: .equinox))
        let draftDay = state.events.selectedDate.addingDays(-42)
        let date = draftDay.date(in: state.calendar)
        state.collapseNewEvent(NewEventFormState(dates: (date, date.addingTimeInterval(3600))))
        try await waitForLayout(window)
        let menu = try dayMenu()
        XCTAssertEqual(menu.items.first?.title, String(localized: "Resume draft", bundle: .equinox))
        menu.performActionForItem(at: 0)
        try await waitUntil("Day menu restores the original date") { state.panel.newEventInitialDate == draftDay }
        XCTAssertTrue(state.panel.isNewEventSheetPresented)
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
    }

    func testDayMenuOpensTheChosenOccurrenceWithAgendaHidden() async throws {
        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")))
        defer { context.cleanUp() }
        let state = context.appState
        let day = CalendarDate(date: context.now, calendar: state.calendar).addingDays(1)
        let start = day.date(in: state.calendar)
        let review = start.addingTimeInterval(10 * 3600)
        let local = context.event(start: review, title: "Design review", calendarIdentifier: "local")
        let shared = context.event(start: review, title: local.title, calendarIdentifier: "shared")
        XCTAssertEqual(local.id, shared.id)
        let morning = context.event(start: start, title: "Conference", isAllDay: true)
        let later = (11...15).map { hour in
            context.event(start: start.addingTimeInterval(Double(hour) * 3600), title: "Session \(hour)")
        }
        let entries = [("local", "Personal"), ("shared", "Studio")].map { id, source in
            CalendarListEntry.calendar(SelectableCalendar(id: id, title: "Work", sourceTitle: source, isSelected: true,
                colorRed: 0.3, colorGreen: 0.4, colorBlue: 0.7, colorAlpha: 1, allowsContentModifications: true))
        }
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [morning, local, shared] + later],
                                            calendarEntries: entries + CalendarTestContext.workCalendarEntries)
        }
        await context.finishInitialization()
        state.preferences.showsAgenda = false
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics)
            .frame(width: metrics.panelWidth).fixedSize(horizontal: false, vertical: true))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let dateLabel = EquinoxFormatters.fullDate(day, locale: try XCTUnwrap(state.displayCalendar.locale))
        let cell = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityLabel?() == dateLabel })
        let frame = try XCTUnwrap(cell.accessibilityFrame?())
        let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        let opened = OpenedMenuCapture()
        NotificationCenter.default.addObserver(opened, selector: #selector(OpenedMenuCapture.didOpen(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(opened) }
        XCTAssertEqual(cell.accessibilityPerformShowMenu?(), true)
        try await waitUntil("Show Menu opens the same day for assistive input") { opened.menu != nil }
        let accessibleTitles = try XCTUnwrap(opened.menu).items.map(\.title)
        let menu = try contextMenu(at: point, in: view, window: window)
        XCTAssertEqual(accessibleTitles, menu.items.map(\.title))
        XCTAssertNotEqual(state.events.selectedDate, day, "Inspecting the menu must preserve the current selection")
        XCTAssertTrue(menu.items.contains { $0.title == dateLabel })
        let allDay = String(localized: "All-day", bundle: .equinox)
        XCTAssertTrue(menu.items.contains { $0.title == "\(allDay) · Conference" })
        let clock = EquinoxFormatters.shortTime(review, timeZone: state.calendar.timeZone)
        let matches = menu.items.filter { $0.title.hasPrefix("\(clock) · Design review") }
        XCTAssertEqual(matches.map(\.title), ["\(clock) · Design review · Work (Personal)", "\(clock) · Design review · Work (Studio)"])
        let more = try XCTUnwrap(menu.items.first { $0.title == String(localized: "More Events", bundle: .equinox) }?.submenu)
        more.update()
        XCTAssertEqual(more.items.map(\.title), later.suffix(3).map {
            "\(EquinoxFormatters.shortTime($0.startDate, timeZone: state.calendar.timeZone)) · \($0.title)"
        })
        menu.performActionForItem(at: menu.index(of: try XCTUnwrap(matches.last)))
        try await waitUntil("The matching event and date open") {
            state.events.selectedDate == day && state.panel.eventInDetailDrawer == shared
        }
        XCTAssertFalse(state.preferences.showsAgenda)
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        XCTAssertTrue(context.store.deletedOccurrences.isEmpty)
    }

    func testDayMenuSelectsTheCurrentOccurrenceDayAndPreservesSelectionWhenItDisappears() async throws {
        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")))
        defer { context.cleanUp() }
        let state = context.appState
        let originalSelection = state.events.selectedDate
        let day = originalSelection.addingDays(1)
        let movedDay = day.addingDays(1)
        let event = context.event(start: day.date(in: state.calendar), title: "Budget review", isRecurring: false)
        let moved = context.event(start: movedDay.date(in: state.calendar), title: event.title, isRecurring: false)
        context.showWorkEvents([event], on: day)
        await context.finishInitialization()
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics)
            .frame(width: metrics.panelWidth).fixedSize(horizontal: false, vertical: true))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        func menuAction(on day: CalendarDate) async throws -> () -> Void {
            try await waitForLayout(window)
            let label = EquinoxFormatters.fullDate(day, locale: try XCTUnwrap(state.displayCalendar.locale))
            let cell = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityLabel?() == label })
            let rect = try XCTUnwrap(cell.accessibilityFrame?())
            let point = window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
            let menu = try contextMenu(at: point, in: view, window: window)
            let index = try XCTUnwrap(menu.items.firstIndex { $0.title.hasSuffix(event.title) })
            return { menu.performActionForItem(at: index) }
        }

        let openMovedEvent = try await menuAction(on: day)
        context.showWorkEvents([moved], on: movedDay)
        await state.events.syncFromCalendarStore()
        openMovedEvent()
        XCTAssertEqual(state.panel.eventInDetailDrawer, moved)
        XCTAssertEqual(state.events.selectedDate, movedDay)

        state.dismissEventDrawer()
        state.selectDate(originalSelection)
        let openRemovedEvent = try await menuAction(on: movedDay)
        context.showWorkEvents([], on: movedDay)
        await state.events.syncFromCalendarStore()
        openRemovedEvent()
        XCTAssertNil(state.panel.eventInDetailDrawer)
        XCTAssertEqual(state.events.selectedDate, originalSelection)
    }

    func testBusyTodayMenuAdvancesWithTheClockAndKeepsEveryOccurrence() async throws {
        let day = CalendarDate(year: 2026, monthIndex: 11, day: 10)
        let midnight = day.date(in: .equinoxGregorian(timeZone: .gmt))
        func at(_ hour: Double) -> Date { midnight.addingTimeInterval(hour * 3600) }
        var instant = at(15)
        let context = try CalendarTestContext(clock: { instant })
        defer { context.cleanUp() }
        let state = context.appState
        let allDay = context.event(start: midnight, title: "Out of office", isAllDay: true)
        let early = (8...10).map { context.event(start: at(Double($0)), title: "Morning \($0)") }
        let declined = context.event(start: at(14), end: at(16), title: "Optional review", participationStatus: .declined)
        let current = context.event(start: at(14.5), end: at(15.25), title: "Proofreading")
        let next = context.event(start: at(15.5), title: "Cover review")
        let last = context.event(start: at(17), title: "Send to print")
        let other = [allDay] + early + [declined]
        let events = other + [current, next, last]
        context.showWorkEvents(events, on: day)
        await context.finishInitialization()
        state.preferences.showsAgenda = false
        state.selectDate(day.addingDays(-1))

        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics)
            .frame(width: metrics.panelWidth).fixedSize(horizontal: false, vertical: true))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        let dateLabel = EquinoxFormatters.fullDate(day, locale: try XCTUnwrap(state.displayCalendar.locale))
        func dayCell() throws -> AnyObject {
            try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityLabel?() == dateLabel })
        }
        func dayMenu() throws -> NSMenu {
            let frame = try XCTUnwrap(try dayCell().accessibilityFrame?())
            return try contextMenu(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: view, window: window)
        }
        func title(_ event: DayEvent) -> String { EquinoxFormatters.dayEventSummary(event, calendar: state.displayCalendar) }
        let titles = Set(events.map(title))
        let menu = try dayMenu()
        let visible = menu.items.filter { titles.contains($0.title) }
        XCTAssertEqual(visible.map(\.title), [current, next, last].map(title))
        let remainingTime = try XCTUnwrap(EquinoxFormatters.timeRemaining(until: current.endDate, from: instant, calendar: state.calendar))
        XCTAssertEqual(visible.map(\.subtitle), [remainingTime, EquinoxFormatters.relativeTime(until: next.startDate, from: instant, calendar: state.calendar), nil])
        let hint = try XCTUnwrap(try dayCell().accessibilityHelp?())
        XCTAssertTrue(hint.contains(current.title) && hint.contains(remainingTime))
        let overflow = try XCTUnwrap(menu.items.compactMap(\.submenu).first)
        overflow.update()
        XCTAssertEqual(overflow.items.map(\.title), other.map(title))
        XCTAssertEqual(state.events.selectedDate, day.addingDays(-1))

        instant = current.endDate
        state.events.refreshTodayAndMeetingIndicator()
        try await waitForLayout(window)
        let updated = try dayMenu()
        let upcoming = updated.items.filter { titles.contains($0.title) }
        XCTAssertEqual(upcoming.map(\.title), [next, last].map(title))
        let untilNext = try XCTUnwrap(EquinoxFormatters.relativeTime(until: next.startDate, from: instant, calendar: state.calendar))
        XCTAssertEqual(upcoming.first?.subtitle, untilNext)
        let updatedHint = try XCTUnwrap(try dayCell().accessibilityHelp?())
        XCTAssertTrue(updatedHint.contains(next.title) && updatedHint.contains(untilNext))
        let remaining = try XCTUnwrap(updated.items.compactMap(\.submenu).first)
        remaining.update()
        XCTAssertEqual(remaining.items.map(\.title), (other + [current]).map(title))
        remaining.performActionForItem(at: try XCTUnwrap(remaining.items.firstIndex { $0.title == title(current) }))
        try await waitUntil("A finished meeting opens from the submenu") {
            state.events.selectedDate == day && state.panel.eventInDetailDrawer == current
        }
    }

    func testPanelMonthAndYearMenusShowCivilDateAndNavigateIndependently() async throws {
        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati")))
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let metrics = SizeMetrics.metrics(for: .small)
        state.isPinned = true
        state.selectDate(CalendarDate(year: 2028, monthIndex: 0, day: 31))

        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        var dateNavigatorRequested = false
        let bar = PanelCommandBar(appState: state, metrics: metrics, showsDateNavigator: Binding(
            get: { dateNavigatorRequested }, set: { dateNavigatorRequested = $0 }
        ))
            .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
        let view = NSHostingView(rootView: bar)
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        let observer = OpenedMenuCapture()
        NotificationCenter.default.addObserver(observer, selector: #selector(OpenedMenuCapture.didOpen(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(observer) }

        func open(_ help: String, selected: String) async throws -> NSMenu {
            try await waitForLayout(window)
            let control = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .menuButton && $0.accessibilityHelp?() == help
            }, help)
            // AppKit can expose a styled menu title as an attributed string.
            let title = (control as? NSObject)?.value(forKey: "accessibilityTitle")
            XCTAssertEqual((title as? NSAttributedString)?.string ?? title as? String, selected)
            let frame = try XCTUnwrap(control.accessibilityFrame?())
            let center = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
            observer.menu = nil
            try click(at: center, in: window)
            try await waitUntil("Native calendar menu opened") { observer.menu != nil }
            let menu = try XCTUnwrap(observer.menu)
            XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), [selected])
            return menu
        }
        func choose(_ title: String, in menu: NSMenu) throws {
            menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == title }))
        }

        let names = state.displayCalendar.standaloneMonthSymbols.map { $0.capitalized(with: state.displayCalendar.locale) }
        let monthHelp = String(localized: "Choose month", bundle: .equinox)
        let yearHelp = String(localized: "Choose year", bundle: .equinox)
        let months = try await open(monthHelp, selected: names[0])
        XCTAssertEqual(months.items.filter(\.isEnabled).map(\.title), names)
        let next = String(localized: "Next month", bundle: .equinox)
        let leapDay = CalendarDate(year: 2028, monthIndex: 1, day: 29)
        let nextButton = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityLabel?() == next })
        let date = EquinoxFormatters.fullDate(leapDay, locale: try XCTUnwrap(state.displayCalendar.locale))
        XCTAssertEqual(nextButton.accessibilityHelp?(), "\(next)\n\(date)")
        try choose(names[1], in: months)
        try await waitUntil("January 31 moves to leap day") {
            state.events.selectedDate == CalendarDate(year: 2028, monthIndex: 1, day: 29)
        }
        let years = try await open(yearHelp, selected: "2028")
        try choose(String(localized: "Go to Date…", bundle: .equinox), in: years)
        XCTAssertTrue(dateNavigatorRequested)
        dateNavigatorRequested = false
        try choose("2031", in: years)
        try await waitUntil("Changing year preserves February and clamps leap day") {
            state.events.selectedDate == CalendarDate(year: 2031, monthIndex: 1, day: 28)
        }
        for boundary in [CalendarDate.minimumSupported, .maximumSupported] {
            state.selectDate(boundary)
            let menu = try await open(yearHelp, selected: String(boundary.year))
            let choices = menu.items.filter(\.isEnabled).compactMap { Int($0.title) }
            XCTAssertGreaterThan(choices.count, 1)
            XCTAssertEqual(choices, choices.sorted())
            XCTAssertTrue(choices.allSatisfy { (CalendarDate.minYear...CalendarDate.maxYear).contains($0) })
        }
    }

    func testPinShortcutTogglesOnlyForUnmodifiedInputInTheGrid() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = draftPanel(for: state)
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func sendPin(_ characters: String, modifiers: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 35))
            NSApp.postEvent(event, atStart: true)
        }
        let initial = state.isPinned
        try sendPin("p", modifiers: .control)
        try await waitForLayout(window)
        XCTAssertEqual(state.isPinned, initial)
        try sendPin("з")
        try await waitUntil("The Russian layout can pin the panel") { state.isPinned != initial }
        try sendPin("p")
        try await waitUntil("The next press restores the original pin state") { state.isPinned == initial }
        state.presentNewEvent(on: state.events.selectedDate)
        try await waitForLayout(window)
        try sendPin("p")
        try await waitForLayout(window)
        XCTAssertEqual(state.isPinned, initial, "Typing in the draft must preserve the window mode")
    }

    func testCommandCommaOpensSettingsBeforeOpeningTheMoreMenu() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let policy = NSApp.activationPolicy()
        let identifier = NSUserInterfaceItemIdentifier("equinoxSettingsWindow")
        XCTAssertFalse(NSApp.windows.contains { $0.identifier == identifier })
        let controller = PanelWindowController(appState: context.appState)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer {
            for settings in NSApp.windows where settings.identifier == identifier {
                if settings.isVisible { settings.close() }
                settings.identifier = nil
            }
            controller.hide()
            NSStatusBar.system.removeStatusItem(item)
            NSApp.setActivationPolicy(policy)
        }
        NSApp.setActivationPolicy(.accessory)
        controller.show(statusItem: item, isPinned: false)
        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? KeyablePanel }.first {
            controller.isEquinoxCalendarWindow($0, statusItem: item)
        })
        try await waitForLayout(panel)
        func commandComma() throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43))
        }
        func visibleSettings() -> NSWindow? { NSApp.windows.first { $0.identifier == identifier && $0.isVisible } }
        NSApp.postEvent(try commandComma(), atStart: true)
        try await waitUntil("Command-comma opens Settings from a fresh panel") { visibleSettings() != nil }
        try XCTUnwrap(visibleSettings()).close()
        panel.makeKeyAndOrderFront(nil)
        context.appState.presentNewEvent(on: context.appState.events.selectedDate)
        try await waitUntil("The event title has keyboard focus") { (panel.firstResponder as? NSTextView)?.isFieldEditor == true }
        let editor = try XCTUnwrap(panel.firstResponder as? NSTextView)
        disableAutomaticTextServices(in: editor)
        let title = "Train, return trip"
        editor.insertText(title, replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(try panel.performKeyEquivalent(with: commandComma()))
        try await waitUntil("Command-comma opens Settings while editing an event title") { visibleSettings() != nil }
        try XCTUnwrap(visibleSettings()).close()
        panel.makeKeyAndOrderFront(nil)
        try await waitForLayout(panel)
        XCTAssertTrue(context.appState.panel.isNewEventSheetPresented)
        XCTAssertEqual(editor.string, title)
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
    }

    func testDateNavigatorPreviewsWithoutMovingAndCommitsOnlyOnReturn() async throws {
        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let initial = CalendarDate(year: 2011, monthIndex: 11, day: 30) // A civil day skipped in Apia.
        let target = CalendarDate(year: 2040, monthIndex: 11, day: 30)
        state.selectDate(initial)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 600),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: MainPanelView(appState: state))
        defer { window.orderOut(nil); window.contentView = nil }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        func key(_ characters: String, _ code: UInt16, in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
        }
        func send(_ characters: String, _ code: UInt16, to window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws {
            NSApp.sendEvent(try XCTUnwrap(key(characters, code, in: window, modifiers: modifiers)))
        }
        let locale = state.displayCalendar.locale ?? EquinoxFormatters.appLocale
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        for confirm in [false, true] {
            try send("T", 17, to: window, modifiers: [.command, .shift])
            try await waitUntil("The panel shortcut opens a date picker at the selected civil day") {
                window.childWindows?.contains { $0.isVisible && self.datePickerShows(initial, in: $0, locale: locale) } == true
            }
            let popover = try XCTUnwrap(window.childWindows?.first { $0.isVisible && datePickerShows(initial, in: $0, locale: locale) })
            try send(right, 124, to: popover, modifiers: .function)
            try send(right, 124, to: popover, modifiers: .function)
            for (digit, code) in [("2", UInt16(19)), ("0", 29), ("4", 21), ("0", 29)] {
                try send(digit, code, to: popover)
            }
            try await waitUntil("Typing a year updates the weekday preview") { self.datePickerShows(target, in: popover, locale: locale) }
            XCTAssertEqual(state.events.selectedDate, initial)
            try send(confirm ? "\r" : "\u{1b}", confirm ? 36 : 53, to: popover)
            try await waitUntil("Only the date picker closes") { !popover.isVisible }
            XCTAssertTrue(window.isVisible)
            XCTAssertEqual(state.events.selectedDate, confirm ? target : initial)
            XCTAssertFalse(state.panel.isNewEventSheetPresented)
        }
        try send(right, 124, to: window, modifiers: .function)
        try await waitUntil("Arrow navigation resumes at the confirmed date") {
            state.events.selectedDate == target.addingDays(1)
        }
        // Model Cyrillic input on the host layout's Command-T key, including non-QWERTY test hosts.
        let todayKey = try XCTUnwrap((UInt16(0)..<128).lazy.compactMap { key("е", $0, in: window) }
            .first { $0.characters(byApplyingModifiers: .command)?.lowercased() == "t" })
        NSApp.postEvent(todayKey, atStart: true)
        try await waitUntil("Today returns from the distant date with a non-Latin input source") {
            state.events.selectedDate == state.events.todayDate
        }
    }

    func testDateLinkDismissesTheStagedDateNavigator() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let initial = CalendarDate(year: 2028, monthIndex: 1, day: 15)
        let destination = CalendarDate(year: 2031, monthIndex: 6, day: 14)
        state.selectDate(initial)
        let restore = enableManualAccessibility()
        defer { restore() }
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 600),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: MainPanelView(appState: state))
        defer { window.orderOut(nil); window.contentView = nil }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        let locale = try XCTUnwrap(state.displayCalendar.locale)
        func navigator(showing day: CalendarDate) -> NSWindow? {
            window.childWindows?.first { $0.isVisible && datePickerShows(day, in: $0, locale: locale) }
        }
        for (link, expected) in [("2031-07-14", destination), ("2031-07-14", destination), ("now", state.events.todayDate)] {
            window.makeKeyAndOrderFront(nil)
            try await waitForLayout(window)
            try await waitUntil("The calendar panel can receive the shortcut") { window.isKeyWindow }
            let selected = state.events.selectedDate
            let open = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "T", charactersIgnoringModifiers: "T", isARepeat: false, keyCode: 17))
            NSApp.sendEvent(open)
            try await waitUntil("Navigator opens on the selected day") {
                state.panel.showsDateNavigator && navigator(showing: selected) != nil
            }
            let popover = try XCTUnwrap(navigator(showing: selected))
            let staged = selected.addingDays(1)
            let label = EquinoxFormatters.fullDate(staged, locale: locale)
            let picker = try XCTUnwrap(popover.contentView)
            let cell = try XCTUnwrap(accessibilityDescendants(of: picker).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
            })
            XCTAssertEqual(cell.accessibilityPerformPress?(), true)
            try await waitUntil("A different day is staged without changing the panel") {
                self.datePickerShows(staged, in: popover, locale: locale) && state.events.selectedDate == selected
            }
            XCTAssertFalse(state.navigateToDeepLinkDateString("2031-02-29"))
            XCTAssertTrue(state.panel.showsDateNavigator)
            await state.refreshCalendarAccessStatus()
            try await waitForLayout(popover)
            try await waitUntil("Refreshing preserves the visible navigator and its staged day") {
                state.panel.showsDateNavigator && navigator(showing: staged) != nil
            }
            XCTAssertTrue(state.navigateToDeepLinkDateString(link))
            try await waitUntil("A valid date link dismisses the uncommitted navigator") {
                !state.panel.showsDateNavigator && navigator(showing: staged) == nil
            }
            XCTAssertEqual(state.events.selectedDate, expected)
            XCTAssertTrue(window.isVisible)
        }
    }

    func testToolbarDatePickerSharesTheWeekStartAndStagesMouseSelection() async throws {
        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        defer { context.cleanUp() }
        let state = context.appState
        let initial = CalendarDate(year: 2028, monthIndex: 1, day: 29)
        let friday = CalendarDate(year: 2028, monthIndex: 2, day: 10)
        let meeting = context.event(start: friday.date(in: state.calendar).addingTimeInterval(15.5 * 3600), title: "Design review")
        let other = context.event(start: meeting.endDate, title: "Press check")
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [friday: [meeting, other]],
                calendarEntries: CalendarTestContext.workCalendarEntries, fetchedDayJulians: IndexSet(integer: initial.julian))
        }
        await context.finishInitialization()
        state.preferences.weekStartWeekday = 4 // Thursday
        state.preferences.sizePreference = SizePreference.small.rawValue
        state.selectDate(initial)
        let start = initial.date(in: state.calendar)
        state.collapseNewEvent(NewEventFormState(dates: (start, start.addingTimeInterval(3600))))
        let metrics = SizeMetrics.metrics(for: .small)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.panelWidth, height: 600),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: MainPanelView(appState: state))
        defer { window.orderOut(nil); window.contentView = nil }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        let locale = state.displayCalendar.locale ?? EquinoxFormatters.appLocale
        func findButton(_ label: String, in owner: NSWindow) -> AnyObject? {
            guard let content = owner.contentView else { return nil }
            return accessibilityDescendants(of: content).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
            }
        }
        func button(_ label: String, in owner: NSWindow) throws -> AnyObject {
            try XCTUnwrap(findButton(label, in: owner), label)
        }
        func press(_ label: String, in owner: NSWindow) throws {
            let rect = try XCTUnwrap(try button(label, in: owner).accessibilityFrame?())
            try click(at: owner.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY)), in: owner)
        }
        func pressArrow(_ key: Int, code: UInt16, in owner: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws {
            let arrow = String(UnicodeScalar(key)!)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers.union(.function),
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: owner.windowNumber, context: nil,
                characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: code))
            NSApp.sendEvent(event)
        }
        func checkModifiedReturn(in popover: NSWindow) async throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: popover.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            NSApp.sendEvent(event)
            try await waitForLayout(popover)
            XCTAssertTrue(popover.isVisible, "Only plain Return confirms the date")
            XCTAssertEqual(state.events.selectedDate, initial)
        }
        func schedule(in popover: NSWindow) -> String? {
            guard let view = popover.contentView else { return nil }
            return accessibilityDescendants(of: view).first {
                $0.accessibilityLabel?() == String(localized: "Agenda", bundle: .equinox)
            }?.accessibilityValue?() as String?
        }
        let goToDate = String(localized: "Go to Date", bundle: .equinox)
        func open() async throws -> NSWindow {
            try await waitForLayout(window)
            try press(goToDate, in: window)
            try await waitUntil("A click opens the calendar from the toolbar") {
                window.childWindows?.contains(where: \.isVisible) == true
            }
            let popover = try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
            try await waitForLayout(popover)
            return popover
        }
        let previous = String(localized: "Previous month", bundle: .equinox)
        let next = String(localized: "Next month", bundle: .equinox)
        let cancel = String(localized: "Cancel", bundle: .equinox)
        let show = String(localized: "Show", bundle: .equinox)
        let showWidth = NSHostingView(rootView: Button(show) {}.buttonStyle(EquinoxButtonStyle(variant: .prominent))
            .keyboardShortcut(.defaultAction).fixedSize()).fittingSize.width
        let fridayTitle = EquinoxFormatters.fullDate(friday, locale: locale)
        try await waitForLayout(window)
        let resumeDraft = String(localized: "Resume draft", bundle: .equinox)
        try await waitUntil("Date and draft buttons are accessible in the new window") {
            findButton(goToDate, in: window) != nil && findButton(resumeDraft, in: window) != nil
        }
        let jumpFrame = try XCTUnwrap(try button(goToDate, in: window).accessibilityFrame?())
        let draftFrame = try XCTUnwrap(try button(resumeDraft, in: window).accessibilityFrame?())
        XCTAssertLessThanOrEqual(jumpFrame.maxX, draftFrame.minX)
        for confirm in [false, true] {
            let popover = try await open()
            let showFrame = try XCTUnwrap(try button(show, in: popover).accessibilityFrame?())
            XCTAssertGreaterThanOrEqual(showFrame.width, showWidth - 1, "The compact picker must fit its full confirmation label")
            XCTAssertTrue(datePickerShows(initial, in: popover, locale: locale))
            XCTAssertEqual(schedule(in: popover), String(localized: "No events", bundle: .equinox))
            let originalFetchCount = context.store.fetchedRanges.count
            try await checkModifiedReturn(in: popover)
            try press(next, in: popover)
            try await waitUntil("Browsing shows March while the panel stays in February") {
                self.datePickerShows(initial.addingMonthsPreservingDay(1), in: popover, locale: locale)
            }
            XCTAssertEqual(schedule(in: popover), String(localized: "Schedule not loaded", bundle: .equinox))
            XCTAssertEqual(try button(fridayTitle, in: popover).accessibilityValue?() as String?, EquinoxFormatters.eventCount(2))
            let fridayFrame = try XCTUnwrap(try button(fridayTitle, in: popover).accessibilityFrame?())
            let thursdayTitle = EquinoxFormatters.fullDate(friday.addingDays(-1), locale: locale)
            let thursdayFrame = try XCTUnwrap(try button(thursdayTitle, in: popover).accessibilityFrame?())
            let content = try XCTUnwrap(popover.contentView)
            let grid = try XCTUnwrap(accessibilityDescendants(of: content).first {
                $0.accessibilityLabel?() == String(localized: "Calendar grid", bundle: .equinox)
            }?.accessibilityFrame?())
            XCTAssertEqual(thursdayFrame.minX, grid.minX, accuracy: 1)
            XCTAssertEqual(fridayFrame.minX - thursdayFrame.minX, metrics.cellSize, accuracy: 1)
            XCTAssertEqual(fridayFrame.height, metrics.cellSize, accuracy: 1)
            try press(fridayTitle, in: popover)
            try await waitUntil("The full weekday and date follow the clicked day") { self.datePickerShows(friday, in: popover, locale: locale) }
            let time = EquinoxFormatters.timeRange(from: meeting.startDate, to: meeting.endDate, timeZone: state.calendar.timeZone)
            XCTAssertEqual(schedule(in: popover), [EquinoxFormatters.eventCount(2), time, meeting.title, meeting.calendarTitle].joined(separator: ", "))
            XCTAssertEqual(try button(show, in: popover).accessibilityFrame?(), showFrame,
                           "Previewing events must not move the confirmation button")
            XCTAssertEqual(context.store.fetchedRanges.count, originalFetchCount)
            if !confirm {
                try pressArrow(NSRightArrowFunctionKey, code: 124, in: popover, modifiers: [.control, .option])
                try await waitForLayout(popover)
                XCTAssertTrue(datePickerShows(friday, in: popover, locale: locale))
                try pressArrow(NSRightArrowFunctionKey, code: 124, in: popover)
                try await waitUntil("Arrow keys continue from the clicked day") {
                    self.datePickerShows(friday.addingDays(1), in: popover, locale: locale)
                }
            }
            XCTAssertEqual(state.events.selectedDate, initial)
            try await checkModifiedReturn(in: popover)
            try press(confirm ? show : cancel, in: popover)
            try await waitUntil("Only the navigator closes") { !popover.isVisible }
            XCTAssertTrue(window.isVisible)
            XCTAssertEqual(state.events.selectedDate, confirm ? friday : initial)
        }
        for (limit, unavailable) in [(CalendarDate.minimumSupported, previous), (.maximumSupported, next)] {
            state.selectDate(limit)
            let popover = try await open()
            XCTAssertFalse(try button(unavailable, in: popover).isAccessibilityEnabled?() ?? true)
            let today = state.events.todayDate
            let todayTitle = String(localized: "Today", bundle: .equinox)
            let fetches = context.store.fetchedRanges.count
            try press(todayTitle, in: popover)
            try await waitUntil("Today previews the current local day without closing the picker") {
                self.datePickerShows(today, in: popover, locale: locale, relativeLabel: todayTitle)
            }
            XCTAssertFalse(try button(todayTitle, in: popover).isAccessibilityEnabled?() ?? true)
            XCTAssertEqual(state.events.selectedDate, limit)
            XCTAssertEqual(context.store.fetchedRanges.count, fetches)
            if limit == .minimumSupported {
                try pressArrow(NSLeftArrowFunctionKey, code: 123, in: popover)
                try await waitUntil("Arrow navigation resumes from today") {
                    self.datePickerShows(today.addingDays(-1), in: popover, locale: locale,
                                         relativeLabel: String(localized: "Yesterday", bundle: .equinox))
                }
                try press(cancel, in: popover)
                try await waitUntil("Cancel restores the original date") { !popover.isVisible && state.events.selectedDate == limit }
            } else {
                try press(show, in: popover)
                try await waitUntil("Show commits the preview of today") { !popover.isVisible && state.events.selectedDate == today }
            }
        }
        XCTAssertEqual(state.panel.collapsedNewEvent?.startDate, start)
        XCTAssertTrue(context.store.operations.isEmpty)
    }

    func testMoreMenuKeepsAgendaHeightPresetsInSyncWithSettings() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        context.showWorkEvents([], on: state.events.todayDate)
        await context.finishInitialization()
        let metrics = SizeMetrics.metrics(for: .small)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let view = NSHostingView(rootView: PanelCommandBar(appState: state, metrics: metrics, showsDateNavigator: .constant(false))
            .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        let observer = OpenedMenuCapture()
        NotificationCenter.default.addObserver(observer, selector: #selector(OpenedMenuCapture.didOpen(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(observer) }
        let height = String(localized: "Agenda height", bundle: .equinox)
        let standard = String(localized: "Standard height", bundle: .equinox)
        let expanded = String(localized: "Expanded height", bundle: .equinox)

        func openMoreMenu() async throws -> NSMenu {
            try await waitForLayout(window)
            let button = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .menuButton && $0.accessibilityIdentifier?() == "ellipsis"
            })
            let frame = try XCTUnwrap(button.accessibilityFrame?())
            observer.menu = nil
            try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
            try await waitUntil("More actions opened") { observer.menu != nil }
            return try XCTUnwrap(observer.menu)
        }

        state.preferences.agendaHeightRatio = (AgendaLayout.defaultHeightRatio + AgendaLayout.maximumHeightRatio) / 2
        for (title, ratio) in [(expanded, AgendaLayout.maximumHeightRatio), (standard, AgendaLayout.defaultHeightRatio)] {
            let moreMenu = try await openMoreMenu()
            let menu = try XCTUnwrap(moreMenu.item(withTitle: height)?.submenu)
            let checked = menu.items.filter { $0.state == .on }.map(\.title)
            XCTAssertEqual(checked, title == expanded ? [] : [expanded])
            menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == title }))
            try await waitUntil("Menu updates the same height as Settings") { state.preferences.agendaHeightRatio == ratio }
        }
        state.preferences.showsAgenda = false
        let moreMenu = try await openMoreMenu()
        XCTAssertNil(moreMenu.item(withTitle: height))
    }

    func testPinnedToolbarDragHandleReceivesMouseDownWithoutCoveringNeighboringControls() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.isPinned = true
        state.selectDate(CalendarDate(year: 2026, monthIndex: 4, day: 17))
        let metrics = SizeMetrics.metrics(for: .small)
        let barWidth = metrics.panelWidth - 2 * EquinoxDesign.panelPadding
        let window = DragTrackingWindow(contentRect: NSRect(x: 0, y: 0, width: barWidth, height: metrics.commandBarHeight),
                                        styleMask: [.borderless], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: PanelCommandBar(appState: state, metrics: metrics, showsDateNavigator: .constant(false)))
        window.contentView = view
        defer { window.contentView = nil }
        try await waitForLayout(window)
        func handle(in root: NSView) -> PanelDragHandle.DragView? {
            if let grip = root as? PanelDragHandle.DragView { return grip }
            return root.subviews.lazy.compactMap { handle(in: $0) }.first
        }
        let grip = try XCTUnwrap(handle(in: view))
        let rect = view.convert(grip.bounds, from: grip)
        XCTAssertGreaterThanOrEqual(rect.width, metrics.toolbarButtonSize)
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let hit = view.hitTest(view.convert(center, to: view.superview))
        XCTAssertIdentical(hit, grip)
        let neighbor = NSPoint(x: rect.maxX + metrics.toolbarButtonSize / 2, y: rect.midY)
        XCTAssertNotIdentical(view.hitTest(view.convert(neighbor, to: view.superview)), grip)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(center, to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        hit?.mouseDown(with: down)
        XCTAssertIdentical(window.dragEvent, down)
        state.selectDate(CalendarDate(year: 2026, monthIndex: 8, day: 17))
        try await waitForLayout(window)
        let updated = try XCTUnwrap(handle(in: view))
        let september = view.convert(updated.bounds, from: updated)
        XCTAssertEqual(september.maxX, rect.maxX, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(september.width, metrics.toolbarButtonSize)
        let gripPoint = NSPoint(x: rect.maxX - metrics.toolbarButtonSize / 2, y: rect.midY)
        XCTAssertIdentical(view.hitTest(view.convert(gripPoint, to: view.superview)), updated)
        state.isPinned = false
        try await waitForLayout(window)
        XCTAssertNil(handle(in: view))
    }

    func testUnconfirmedDeletionSurvivesAChangeOfDaySlotAndClosingTheInspector() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let first = state.events.todayDate
        let second = first.addingDays(1)
        let midnight = second.date(in: state.calendar)
        let fields = EventKitEventFields(eventIdentifier: "trip", calendarItemIdentifier: "item", title: "Night train",
                                         location: nil, notes: nil, url: nil, startDate: midnight.addingTimeInterval(-3600),
                                         endDate: midnight.addingTimeInterval(3600), isAllDay: false, calendarIdentifier: "work",
                                         calendarTitle: "Work", isRecurring: false, allowsContentModifications: true, participationRawValue: nil)
        let source = DayEventSource(fields: fields, calendarColorRed: 0, calendarColorGreen: 0,
                                    calendarColorBlue: 1, calendarColorAlpha: 1)
        let rows = await DayEventBuilder.buildDayEvents(from: [source], rangeStart: fields.startDate, rangeEnd: fields.endDate,
                                                        calendar: state.calendar, resolveNativeJoinURL: { _ in nil })
        let evening = try XCTUnwrap(rows[first.date(in: state.calendar)]?.first)
        let morning = try XCTUnwrap(rows[midnight]?.first)
        XCTAssertNotEqual(evening.id, morning.id)
        XCTAssertEqual(evening.deletionTarget, morning.deletionTarget)
        context.showWorkEvents([evening], on: first)
        await context.finishInitialization()
        await state.events.syncFromCalendarStore()
        context.store.onDelete = { [weak context] _ in
            context?.showWorkEvents([evening], on: first)
            throw CalendarStoreError.deletionUnconfirmed
        }
        state.presentEventDetails(evening)
        let restore = enableManualAccessibility()
        defer { restore() }
        let view = NSHostingView(rootView: MainPanelView(appState: state))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await chooseEventAction(String(localized: "Delete event…", bundle: .equinox), in: view, window: window)
        try await waitUntil("Deletion confirmation opened") { window.attachedSheet != nil }
        let sheet = try XCTUnwrap(window.attachedSheet)
        try await waitForLayout(sheet)
        context.showWorkEvents([morning], on: second)
        await state.events.syncFromCalendarStore()
        XCTAssertEqual(state.panel.eventInDetailDrawer, morning)
        try await waitForLayout(window)
        XCTAssertIdentical(window.attachedSheet, sheet, "Refreshing to the next day of the same event must keep the confirmation open")
        XCTAssertTrue(context.store.deletedOccurrences.isEmpty)
        let delete = String(localized: "Delete", bundle: .equinox)
        let confirm = try XCTUnwrap(accessibilityDescendants(of: try XCTUnwrap(sheet.contentView)).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == delete
        })
        XCTAssertEqual(confirm.accessibilityPerformPress?(), true)
        try await waitUntil("Reload shows the surviving day slot") {
            state.panel.eventInDetailDrawer == evening && !state.events.isDeleting(evening)
        }
        let message = CalendarStoreError.deletionUnconfirmed.localizedDescription
        func showsWarning() -> Bool {
            accessibilityDescendants(of: view).contains {
                $0.accessibilityLabel?() == message || ($0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == message)
            }
        }
        try await waitForLayout(window)
        XCTAssertTrue(showsWarning(), "The replacement inspector must retain the result of the confirmed action")
        func button(_ title: String) -> AnyObject? {
            accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == title }
        }
        let dismiss = String(localized: "Dismiss", bundle: .equinox)
        XCTAssertNil(button(dismiss), "A warning in the inspector must not also appear on the calendar")
        let close = try XCTUnwrap(button(String(localized: "Close event panel", bundle: .equinox)))
        XCTAssertEqual(close.accessibilityPerformPress?(), true)
        try await waitForLayout(window)
        XCTAssertTrue(showsWarning(), "Closing the inspector must leave the unresolved warning on the calendar")
        XCTAssertEqual(try XCTUnwrap(button(dismiss)).accessibilityPerformPress?(), true)
        try await waitForLayout(window)
        XCTAssertFalse(showsWarning())
        XCTAssertEqual(context.store.deletedOccurrences, [try XCTUnwrap(evening.deletionTarget)])
    }

    func testAgendaMenuOpenedBeforeARefreshShowsCurrentDetailsAndHonorsRevocation() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let old = context.event(start: context.now, title: "Budget review", location: "Room A")
        let revised = context.event(start: context.now, title: "Budget review", location: "Room B")
        context.showWorkEvents([old], on: day)
        await context.finishInitialization()
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: 300).frame(width: metrics.panelWidth))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        func detailMenuAction() async throws -> () -> Void {
            try await waitForLayout(window)
            let row = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?()?.contains(old.title) == true
            })
            let rect = try XCTUnwrap(row.accessibilityFrame?())
            let menu = try contextMenu(at: window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY)), in: view, window: window)
            let index = try XCTUnwrap(menu.items.firstIndex { $0.title == String(localized: "Show Details", bundle: .equinox) })
            return { menu.performActionForItem(at: index) }
        }
        let showRevised = try await detailMenuAction()
        context.showWorkEvents([revised], on: day)
        await state.events.syncFromCalendarStore()
        showRevised()
        XCTAssertEqual(state.panel.eventInDetailDrawer?.location, "Room B")
        state.dismissEventDrawer()

        let lateAction = try await detailMenuAction()
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .denied) }
        await state.events.syncFromCalendarStore()
        lateAction()
        XCTAssertNil(state.panel.eventInDetailDrawer)
        XCTAssertTrue(context.store.operations.filter { $0 == "delete" || $0 == "create" }.isEmpty)
    }

    func testAgendaDeletionConfirmationTracksTheCurrentOccurrenceAndItsWriteAccess() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let appointment = context.event(start: context.now, title: "Closing inspection", joinURL: nil)
        func load(_ event: DayEvent) async {
            context.showWorkEvents([event], on: day)
            await state.events.syncFromCalendarStore()
        }
        context.showWorkEvents([appointment], on: day)
        await context.finishInitialization()
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: 300).frame(width: metrics.panelWidth))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        func requestDeletion() async throws {
            try await waitForLayout(window)
            let row = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?()?.contains(appointment.title) == true
            })
            let rect = try XCTUnwrap(row.accessibilityFrame?())
            let point = window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
            let menu = try contextMenu(at: point, in: view, window: window)
            let action = String(localized: "Delete…", bundle: .equinox)
            menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == action }))
            try await waitUntil("Agenda row opened its confirmation") { window.attachedSheet != nil }
        }
        try await requestDeletion()
        let sheet = try XCTUnwrap(window.attachedSheet)
        await load(context.event(start: context.now, title: appointment.title, notes: "Updated", joinURL: nil))
        try await waitForLayout(window)
        XCTAssertIdentical(window.attachedSheet, sheet)
        await load(context.event(start: context.now, title: appointment.title, joinURL: nil, allowsContentModifications: false))
        try await waitUntil("An agenda confirmation closes when write access is lost") { window.attachedSheet == nil }
        await state.deleteEventFromAgenda(appointment)
        XCTAssertTrue(context.store.deletedOccurrences.isEmpty)

        await load(appointment)
        try await requestDeletion()
        await load(context.event(start: context.now.addingTimeInterval(60), title: appointment.title, joinURL: nil))
        try await waitUntil("A different occurrence cannot inherit the open confirmation") { window.attachedSheet == nil }
        XCTAssertTrue(context.store.deletedOccurrences.isEmpty)

        await load(appointment)
        try await requestDeletion()
        let currentSheet = try XCTUnwrap(window.attachedSheet)
        try await waitForLayout(currentSheet)
        let confirm = try XCTUnwrap(accessibilityDescendants(of: try XCTUnwrap(currentSheet.contentView)).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == String(localized: "Delete", bundle: .equinox)
        })
        XCTAssertEqual(confirm.accessibilityPerformPress?(), true)
        try await waitUntil("The confirmed occurrence was deleted once") {
            window.attachedSheet == nil && !context.store.deletedOccurrences.isEmpty
        }
        XCTAssertEqual(context.store.deletedOccurrences, [try XCTUnwrap(appointment.deletionTarget)])
    }

    func testCalendarBecomingReadOnlyDisablesDeletionWhileCachedDetailsAreStillVisible() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let event = context.event(start: context.now)
        let day = state.events.todayDate
        context.showWorkEvents([event], on: day)
        await context.finishInitialization()
        state.presentEventDetails(event)
        let restore = enableManualAccessibility()
        defer { restore() }
        let view = NSHostingView(rootView: MainPanelView(appState: state))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.orderOut(nil)
            window.contentView = nil
        }
        window.makeKeyAndOrderFront(nil)
        try await chooseEventAction(String(localized: "Delete event…", bundle: .equinox), in: view, window: window)
        try await waitUntil("Confirmation for the previously writable calendar opened") { window.attachedSheet != nil }
        let readOnly = SelectableCalendar(id: "work", title: "Work", sourceTitle: "Local", isSelected: true,
                                          colorRed: 0, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: false)
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [event]], calendarEntries: [.calendar(readOnly)],
                                            lastFetchError: "Calendar refresh unavailable")
        }
        await state.events.syncFromCalendarStore()
        try await waitUntil("Current calendar rights invalidate the cached deletion confirmation") { window.attachedSheet == nil }
        XCTAssertEqual(state.panel.eventInDetailDrawer?.title, event.title)
        XCTAssertFalse(accessibilityDescendants(of: view).contains {
            $0.accessibilityLabel?() == String(localized: "Event actions", bundle: .equinox)
        })
        XCTAssertTrue(context.store.deletedOccurrences.isEmpty)
    }

    func testOpenInspectorDeletionConfirmationReflectsRenamedAndRescheduledOccurrence() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let original = context.event(start: context.now, title: "Budget preview")
        let updated = context.event(start: context.now, end: context.now.addingTimeInterval(7200), title: "Project handoff")
        let day = state.events.todayDate
        context.showWorkEvents([original], on: day)
        await context.finishInitialization()
        state.presentEventDetails(original)
        let restore = enableManualAccessibility()
        defer { restore() }
        let view = NSHostingView(rootView: MainPanelView(appState: state))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.orderOut(nil)
            window.contentView = nil
        }
        window.makeKeyAndOrderFront(nil)
        try await chooseEventAction(String(localized: "Delete event…", bundle: .equinox), in: view, window: window)
        try await waitUntil("Inspector confirmation opened") { window.attachedSheet != nil }
        let sheet = try XCTUnwrap(window.attachedSheet)
        let content = try XCTUnwrap(sheet.contentView)
        func texts() -> [String] {
            accessibilityDescendants(of: content).filter { $0.accessibilityRole?() == .staticText }
                .compactMap { $0.accessibilityValue?() as String? }
        }
        try await waitUntil("Original title is visible") { texts().contains(original.title) }
        context.showWorkEvents([updated], on: day)
        await state.events.syncFromCalendarStore()
        XCTAssertEqual(state.panel.eventInDetailDrawer, updated)
        let interval = EquinoxFormatters.eventInterval(for: updated, calendar: state.calendar, splitOvernight: true)
        try await waitUntil("Confirmation shows the current title and interval") {
            let displayed = texts()
            return displayed.contains(updated.title) && displayed.contains(interval) && !displayed.contains(original.title)
        }
        XCTAssertIdentical(window.attachedSheet, sheet)
        let confirm = try XCTUnwrap(accessibilityDescendants(of: content).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == String(localized: "Delete", bundle: .equinox)
        })
        XCTAssertEqual(confirm.accessibilityPerformPress?(), true)
        try await waitUntil("Updated occurrence deleted") { window.attachedSheet == nil && !context.store.deletedOccurrences.isEmpty }
        XCTAssertEqual(context.store.deletedOccurrences, [try XCTUnwrap(updated.deletionTarget)])
    }

    func testOpenDeletionConfirmationClosesWhenTheEventBecomesReadOnly() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let writable = context.event(start: context.now)
        let readOnly = context.event(start: context.now, allowsContentModifications: false)
        let day = state.events.todayDate
        context.showWorkEvents([writable], on: day)
        await context.finishInitialization()
        state.presentEventDetails(writable)
        let restore = enableManualAccessibility()
        defer { restore() }
        let view = NSHostingView(rootView: MainPanelView(appState: state))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await chooseEventAction(String(localized: "Delete event…", bundle: .equinox), in: view, window: window)
        try await waitUntil("Confirmation opened for the writable event") { window.attachedSheet != nil }
        context.showWorkEvents([readOnly], on: day)
        await state.events.syncFromCalendarStore()
        try await waitUntil("Losing write access closes the pending confirmation") { window.attachedSheet == nil }
        XCTAssertEqual(state.panel.eventInDetailDrawer, readOnly)
        XCTAssertTrue(context.store.deletedOccurrences.isEmpty)
    }

    func testSameNamedCalendarsIdentifyTheirSourceInTheDraftAndDetails() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let entries = [("work", "Work", "Exchange"), ("other", "Work", "iCloud"), ("trips", "Trips", "iCloud")].map { id, title, source in
            CalendarListEntry.calendar(SelectableCalendar(id: id, title: title, sourceTitle: source, isSelected: id != "other",
                colorRed: 0.2, colorGreen: 0.5, colorBlue: 0.8, colorAlpha: 1, allowsContentModifications: true))
        }
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: entries) }
        await context.finishInitialization()
        let state = context.appState
        let metrics = SizeMetrics.metrics(for: .small)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: EquinoxDesign.panelDefaultHeight),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.orderOut(nil); window.contentView = nil }
        let detail = NSHostingView(rootView: EventDetailView(appState: state, event: context.event(start: context.now, title: ""), metrics: metrics))
        window.contentView = detail
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let elements = accessibilityDescendants(of: detail)
        let join = String(localized: "Join Meeting", bundle: .equinox)
        XCTAssertTrue(elements.contains {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?()?.hasPrefix(join) == true
                && $0.accessibilityLabel?()?.contains("Work (Exchange)") == true
        })
        let names = elements.filter { $0.accessibilityRole?() == .staticText }
            .compactMap { $0.accessibilityValue?() as String? }
        XCTAssertTrue(names.contains("Work (Exchange)"), "The detail identifies the event's calendar: \(names)")

        let deleteTitle = String(localized: "Delete event…", bundle: .equinox)
        try await chooseEventAction(deleteTitle, in: detail, window: window)
        try await waitUntil("Confirmation opens from the detail") { window.attachedSheet != nil }
        let sheet = try XCTUnwrap(window.attachedSheet)
        try await waitForLayout(sheet)
        let confirmation = try XCTUnwrap(sheet.contentView)
        let confirmationText = accessibilityDescendants(of: confirmation).filter { $0.accessibilityRole?() == .staticText }
            .compactMap { $0.accessibilityValue?() as String? }
        XCTAssertTrue(confirmationText.contains("Work (Exchange)"), "The confirmation identifies the same calendar: \(confirmationText)")
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        XCTAssertTrue(sheet.performKeyEquivalent(with: escape))
        try await waitUntil("Cancel returns to the detail") { window.attachedSheet == nil }

        state.presentNewEvent(on: state.events.todayDate)
        let form = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics).environment(\.autocorrectionDisabled, true))
        window.contentView = form
        try await waitUntil("Title receives focus") { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        disableAutomaticTextServices(in: editor)
        editor.insertText("Source selection", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForLayout(window)
        let hiddenStatus = String(localized: "Hidden from the schedule", bundle: .equinox)
        func showsHiddenStatus() -> Bool {
            accessibilityDescendants(of: form).contains {
                $0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == hiddenStatus
            }
        }
        XCTAssertFalse(showsHiddenStatus())
        let picker = try XCTUnwrap(accessibilityDescendants(of: form).first { $0.accessibilityHelp?() == "Work (Exchange)" })
        let frame = try XCTUnwrap(picker.accessibilityFrame?())
        let observer = OpenedMenuCapture()
        NotificationCenter.default.addObserver(observer, selector: #selector(OpenedMenuCapture.didOpen(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(observer) }
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("Calendar choices are visible") { observer.menu != nil }
        let menu = try XCTUnwrap(observer.menu)
        XCTAssertEqual(menu.items.map(\.title).filter { !$0.isEmpty }, [
            String(localized: "Visible", bundle: .equinox), "Work (Exchange)", "Trips",
            String(localized: "Hidden", bundle: .equinox), "Work (iCloud)"
        ])
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == "Work (iCloud)" }))
        try await waitForLayout(window)
        XCTAssertTrue(showsHiddenStatus())
        let confirm = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(window.performKeyEquivalent(with: confirm))
        try await waitUntil("The event is saved and the draft closes") { !state.panel.isNewEventSheetPresented }
        XCTAssertEqual(context.store.createdDrafts.map(\.calendarIdentifier), ["other"])
        let start = try XCTUnwrap(context.store.createdDrafts.first).startDate
        XCTAssertEqual(state.panel.panelFeedback, .savedToHiddenCalendar(id: "other", title: "Work (iCloud)", start: .timed(start)))
        XCTAssertFalse(context.store.operations.contains("select"))
    }

    func testCorrectingStartDatePreservesTheChosenLastRepeatWhenSaving() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let first = CalendarDate(year: 2028, monthIndex: 2, day: 10)
        let limit = first.addingDays(14)
        let later = first.addingDays(21)
        context.showWorkEvents([], on: first)
        await context.finishInitialization()
        let start = first.date(in: state.calendar).addingTimeInterval(9 * 3600)
        var draft = NewEventFormState(dates: (start, start.addingTimeInterval(3600)), calendar: state.calendar)
        draft.title = "Weekly rehearsal"
        draft.recurrenceIndex = 2
        draft.recurrenceEndIndex = 1
        draft.recurrenceEndDay = limit
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        for confirmsLaterDate in [false, true] {
            state.collapseNewEvent(draft)
            state.presentNewEvent(on: first)
            let initialCount = context.store.createdDrafts.count
            let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics))
            let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 750),
                                      styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.orderOut(nil); window.contentView = nil }
            window.makeKeyAndOrderFront(nil)
            try await waitForLayout(window)
            func button(_ label: String, in owner: NSView) throws -> AnyObject {
                try XCTUnwrap(accessibilityDescendants(of: owner).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label }, label)
            }
            let locale = try XCTUnwrap(state.displayCalendar.locale)
            func choose(_ label: String, _ day: CalendarDate) async throws {
                let field = try button(label, in: view)
                let frame = try XCTUnwrap(field.accessibilityFrame?())
                try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
                try await waitUntil("Date calendar opened") { window.childWindows?.contains(where: \.isVisible) == true }
                let calendar = try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
                try await waitForLayout(calendar)
                let target = try button(EquinoxFormatters.fullDate(day, locale: locale), in: XCTUnwrap(calendar.contentView))
                XCTAssertEqual(target.accessibilityPerformPress?(), true)
                try await waitUntil("Day selected") { !calendar.isVisible }
                try await waitForLayout(window)
            }
            let starts = String(localized: "Starts", bundle: .equinox)
            let endRepeat = String(localized: "End date", bundle: .equinox)
            func displayedEnd() throws -> String? { try button(endRepeat, in: view).accessibilityValue?() as String? }
            try await choose(starts, later)
            XCTAssertEqual(try displayedEnd(), EquinoxFormatters.fullDate(later, locale: locale))
            if confirmsLaterDate { try await choose(endRepeat, later) }
            try await choose(starts, first)
            let expected = confirmsLaterDate ? later : limit
            XCTAssertEqual(try displayedEnd(), EquinoxFormatters.fullDate(expected, locale: locale))
            let add = try button(String(localized: "Add", bundle: .equinox), in: view)
            XCTAssertEqual(add.accessibilityPerformPress?(), true)
            try await waitUntil("Recurring event saved") { context.store.createdDrafts.count == initialCount + 1 }
            let saved = try XCTUnwrap(context.store.createdDrafts.last)
            XCTAssertEqual(saved.startDate, start)
            XCTAssertEqual(saved.recurrence?.endDate, expected.addingDays(1).date(in: state.calendar).addingTimeInterval(-1))
        }
    }

    func testTimedDraftResumedEastOfMidnightCanSaveItsLastRepeatOnTheLocalStartDay() async throws {
        let west = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")))
        defer { context.cleanUp() }
        let state = context.appState
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: CalendarTestContext.workCalendarEntries) }
        await context.finishInitialization()
        let start = try XCTUnwrap(west.date(from: DateComponents(year: 2028, month: 3, day: 15, hour: 21)))
        var draft = NewEventFormState(dates: (start, start.addingTimeInterval(3600)), calendar: west)
        draft.title = "Evening shift"
        draft.recurrenceIndex = 1
        draft.recurrenceEndIndex = 1
        state.collapseNewEvent(draft)
        state.presentNewEvent(on: state.events.todayDate)
        let localStart = CalendarDate(date: start, calendar: state.calendar)
        XCTAssertEqual(localStart, draft.recurrenceEndDay.addingDays(1))

        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics).environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 750),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        if let editor = window.fieldEditor(true, for: nil) { disableAutomaticTextServices(in: editor) }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func button(_ label: String) throws -> AnyObject {
            try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label })
        }
        let last = try button(String(localized: "End date", bundle: .equinox))
        XCTAssertEqual(last.accessibilityValue?() as String?, EquinoxFormatters.fullDate(localStart, locale: try XCTUnwrap(state.displayCalendar.locale)))
        let add = try button(String(localized: "Add", bundle: .equinox))
        let rect = try XCTUnwrap(add.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY)), in: window)
        try await waitUntil("A valid timed recurrence saved after crossing midnight between time zones") { context.store.createdDrafts.count == 1 }
        let saved = try XCTUnwrap(context.store.createdDrafts.first)
        XCTAssertEqual(saved.startDate, start)
        XCTAssertEqual(saved.endDate, start.addingTimeInterval(3600))
        XCTAssertEqual(saved.recurrence?.endDate, localStart.addingDays(1).date(in: state.calendar).addingTimeInterval(-1))
    }

    func testResumedTimedDraftCanRepairEitherDateBoundaryBeforeSubmitting() async throws {
        let origin = Calendar.equinoxGregorian(timeZone: .gmt)
        let restore = enableManualAccessibility()
        defer { restore() }
        for isEnd in [false, true] {
            let zone = try XCTUnwrap(TimeZone(secondsFromGMT: (isEnd ? 8 : -8) * 3600))
            let context = try CalendarTestContext(timeZone: zone)
            defer { context.cleanUp() }
            let state = context.appState
            context.showWorkEvents([], on: state.events.todayDate)
            await context.finishInitialization()
            let day: CalendarDate = isEnd ? .maximumSupported : .minimumSupported
            let start = day.date(in: origin).addingTimeInterval(isEnd ? 14.5 * 3600 : 7.5 * 3600)
            let duration: TimeInterval = isEnd ? 5 * 3600 : 3600
            var form = NewEventFormState(dates: (start, start.addingTimeInterval(duration)), calendar: origin)
            form.title = "Shift"
            state.collapseNewEvent(form)
            state.presentNewEvent(on: state.events.todayDate)
            let calendar = state.calendar
            context.store.onCreate = { try $0.validate(calendar: calendar) }

            let metrics = SizeMetrics.metrics(for: .medium)
            let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics).environment(\.autocorrectionDisabled, true))
            let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 750),
                                      styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.orderOut(nil); window.contentView = nil }
            window.makeKeyAndOrderFront(nil)
            try await waitForLayout(window)
            func button(_ label: String, in owner: NSView) throws -> AnyObject {
                try XCTUnwrap(accessibilityDescendants(of: owner).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label }, label)
            }
            let add = String(localized: "Add", bundle: .equinox)
            XCTAssertEqual(try button(add, in: view).isAccessibilityEnabled?(), false)
            let message = CalendarStoreError.dateOutsideSupportedRange.localizedDescription
            XCTAssertTrue(accessibilityDescendants(of: view).contains {
                $0.accessibilityLabel?() == message || ($0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == message)
            })
            let field = isEnd ? String(localized: "Ends", bundle: .equinox) : String(localized: "Starts", bundle: .equinox)
            let frame = try XCTUnwrap(try button(field, in: view).accessibilityFrame?())
            try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
            try await waitUntil("Date picker opened") { window.childWindows?.contains(where: \.isVisible) == true }
            let picker = try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
            try await waitForLayout(picker)
            let target = isEnd ? day.addingDays(1) : day
            let label = EquinoxFormatters.fullDate(target, locale: try XCTUnwrap(state.displayCalendar.locale))
            XCTAssertEqual(try button(label, in: XCTUnwrap(picker.contentView)).accessibilityPerformPress?(), true)
            try await waitUntil("Date chosen") { !picker.isVisible }
            try await waitForLayout(window)
            XCTAssertTrue(context.store.createdDrafts.isEmpty)
            XCTAssertEqual(try button(add, in: view).isAccessibilityEnabled?(), true)
            let submit = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            XCTAssertTrue(window.performKeyEquivalent(with: submit))
            try await waitUntil("Corrected draft submitted") { !context.store.createdDrafts.isEmpty }
            let expectedStart = isEnd ? start : day.date(in: calendar).addingTimeInterval(23.5 * 3600)
            let expectedEnd = isEnd ? target.date(in: calendar) : expectedStart.addingTimeInterval(duration)
            XCTAssertEqual(context.store.createdDrafts.map(\.startDate), [expectedStart])
            XCTAssertEqual(context.store.createdDrafts.map(\.endDate), [expectedEnd])
            try await waitUntil("A valid save closes the corrected draft") { !state.panel.isNewEventSheetPresented }
        }
    }

    func testOpeningDraftDetailsRevealsNotesAboveTheActionBar() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        context.showWorkEvents([], on: state.events.todayDate)
        await context.finishInitialization()
        var draft = NewEventFormState(dates: (context.now, context.now.addingTimeInterval(3600)))
        draft.title = "Review"
        draft.urlString = "relative/meeting"
        draft.notes = "Bring the book dummy"
        state.collapseNewEvent(draft)
        state.presentNewEvent(on: state.events.todayDate)
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: EquinoxDesign.panelDefaultHeight),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let disclosure = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .disclosureTriangle })
        XCTAssertEqual(disclosure.accessibilityPerformPress?(), true)
        let message = CalendarStoreError.invalidURL.localizedDescription
        try await waitUntil("The link error and the notes editor are visible without a manual scroll or a save attempt") {
            guard let scroll = self.firstScrollView(in: view) else { return false }
            let visible = window.convertToScreen(scroll.convert(scroll.bounds, to: nil))
            let nodes = self.accessibilityDescendants(of: view)
            let notes = nodes.first {
                [.textField, .textArea].contains($0.accessibilityRole?()) && $0.accessibilityValue?() as String? == draft.notes
            }
            let error = nodes.first {
                $0.accessibilityLabel?() == message ||
                    ($0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == message)
            }
            guard let notesFrame = notes?.accessibilityFrame?(), let errorFrame = error?.accessibilityFrame?() else { return false }
            return visible.contains(notesFrame) && visible.contains(errorFrame)
        }
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
    }

    func testReturnWhileWritingNotesKeepsTheDraftOpenAndSavesBothLines() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        context.showWorkEvents([], on: state.events.todayDate)
        await context.finishInitialization()
        var form = NewEventFormState(dates: (context.now, context.now.addingTimeInterval(3600)))
        form.title = "Meeting"
        form.notes = "First point"
        state.collapseNewEvent(form)
        state.presentNewEvent(on: state.events.todayDate)
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics).environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 780),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try await waitUntil("The event form receives keyboard input") { window.isKeyWindow }
        try await waitForLayout(window)
        let disclosure = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .disclosureTriangle })
        XCTAssertEqual(disclosure.accessibilityPerformPress?(), true)
        func notesField() -> AnyObject? {
            accessibilityDescendants(of: view).first {
                [.textField, .textArea].contains($0.accessibilityRole?()) && $0.accessibilityValue?() as String? == form.notes
            }
        }
        try await waitUntil("Opening the optional details exposes the notes editor") { notesField() != nil }
        let field = try XCTUnwrap(notesField())
        let frame = try XCTUnwrap(field.accessibilityFrame?())
        let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        try click(at: point, in: window)
        try await waitForLayout(window)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertEqual(editor.string, form.notes)
        let firstLetter = editor.firstRect(forCharacterRange: NSRange(location: 0, length: 1), actualRange: nil)
        XCTAssertEqual(firstLetter.minX, frame.minX, accuracy: EquinoxDesign.spacingSM, "Notes should start at the leading edge")
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        NSApp.sendEvent(enter)
        try await waitForLayout(window)
        XCTAssertTrue(state.panel.isNewEventSheetPresented)
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        XCTAssertEqual(editor.string, "First point\n")
        XCTAssertTrue(window.firstResponder === editor)
        guard context.store.createdDrafts.isEmpty, window.firstResponder === editor else { return }
        editor.insertText("Second point", replacementRange: NSRange(location: NSNotFound, length: 0))
        let add = String(localized: "Add", bundle: .equinox)
        let confirm = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == add })
        let buttonFrame = try XCTUnwrap(confirm.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: buttonFrame.midX, y: buttonFrame.midY)), in: window)
        try await waitUntil("Explicit confirmation saves the complete notes") { context.store.createdDrafts.count == 1 }
        XCTAssertEqual(context.store.createdDrafts.first?.notes, "First point\nSecond point")
    }

    func testTypingAYearInTheDraftCalendarPreviewsThatYearBeforeChoosingADay() async throws {
        let context = try CalendarTestContext(timeZone: .gmt)
        defer { context.cleanUp() }
        let state = context.appState
        let initial = CalendarDate(year: 2028, monthIndex: 2, day: 15)
        context.showWorkEvents([], on: initial)
        await context.finishInitialization()
        let start = initial.date(in: state.calendar).addingTimeInterval(9 * 3600)
        var form = NewEventFormState(dates: (start, start.addingTimeInterval(3600)), calendar: state.calendar)
        form.title = "Meeting"
        state.collapseNewEvent(form)
        state.presentNewEvent(on: initial)

        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics).environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 750),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try await waitUntil("The event form receives keyboard input") { window.isKeyWindow }
        try await waitForLayout(window)
        func button(_ label: String, in owner: NSView) -> AnyObject? {
            accessibilityDescendants(of: owner).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label }
        }
        func clickElement(_ element: AnyObject?, in owner: NSWindow) throws {
            let frame = try XCTUnwrap(try XCTUnwrap(element).accessibilityFrame?())
            try click(at: owner.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: owner)
        }
        let ends = String(localized: "Ends", bundle: .equinox)
        try clickElement(button(ends, in: view), in: window)
        try await waitUntil("End-date calendar opened") { window.childWindows?.contains(where: \.isVisible) == true }
        let popover = try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
        let picker = try XCTUnwrap(popover.contentView)
        try await waitForLayout(popover)
        let field = try XCTUnwrap(accessibilityDescendants(of: picker).first { $0.accessibilityRole?() == .textField })
        func typeYear(_ keys: [(String, UInt16)]) async throws {
            try clickElement(field, in: popover)
            let editor = try XCTUnwrap(popover.firstResponder as? NSTextView)
            editor.selectAll(nil)
            for (text, code) in keys {
                let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: popover.windowNumber, context: nil,
                    characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
                NSApp.sendEvent(key)
                try await waitForLayout(popover)
            }
        }
        try await typeYear([("2", 19), ("\t", 48)])
        XCTAssertEqual(field.accessibilityValue?() as String?, String(CalendarDate.minYear), "Leaving a partial year applies the lower bound")
        try await typeYear([("2", 19), ("0", 29), ("3", 20), ("1", 18), ("\r", 36)])
        XCTAssertTrue(popover.isVisible)
        XCTAssertTrue(state.panel.isNewEventSheetPresented)
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        let locale = try XCTUnwrap(state.displayCalendar.locale)
        let chosen = CalendarDate(year: 2031, monthIndex: 2, day: 20)
        let label = EquinoxFormatters.fullDate(chosen, locale: locale)
        XCTAssertEqual(button(ends, in: view)?.accessibilityValue?() as String?, EquinoxFormatters.fullDate(initial, locale: locale))
        let dayButton = try XCTUnwrap(button(label, in: picker), "Typing the year must reach March 2031")
        XCTAssertEqual(dayButton.accessibilityPerformPress?(), true)
        try await waitUntil("Choosing the displayed day updates the end without submitting") {
            !popover.isVisible && button(ends, in: view)?.accessibilityValue?() as String? == label
        }
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
    }

    func testOpenDraftEndCalendarMakesTodaySelectableAtMidnight() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let first = CalendarDate(year: 2028, monthIndex: 1, day: 29)
        let midnight = first.date(in: calendar)
        var clock = midnight.addingTimeInterval(-1)
        let context = try CalendarTestContext(timeZone: .gmt, clock: { clock })
        defer { context.cleanUp() }
        let state = context.appState
        context.showWorkEvents([], on: first)
        await context.finishInitialization()
        var draft = NewEventFormState(dates: (midnight, first.addingDays(2).date(in: calendar)), calendar: calendar)
        draft.setAllDay(true, calendar: calendar)
        state.collapseNewEvent(draft)
        state.presentNewEvent(on: first)

        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics).environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 750),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func button(_ label: String, in view: NSView) -> AnyObject? {
            accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && ($0.accessibilityLabel?() == label || $0.accessibilityTitle?() == label)
            }
        }
        let endLabel = String(localized: "Ends", bundle: .equinox)
        let todayLabel = String(localized: "Today", bundle: .equinox)
        let end = try XCTUnwrap(button(endLabel, in: view))
        let frame = try XCTUnwrap(end.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("End-date popover opened") { window.childWindows?.contains(where: \.isVisible) == true }
        let popover = try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
        let picker = try XCTUnwrap(popover.contentView)
        try await waitForLayout(popover)
        XCTAssertNil(button(todayLabel, in: picker), "Today precedes the draft's first day")

        clock = midnight
        state.events.refreshTodayAndMeetingIndicator()
        XCTAssertEqual(state.events.todayDate, first)
        try await waitUntil("Today becomes available in the open end-date picker at midnight") {
            button(todayLabel, in: picker) != nil
        }
        let firstLabel = EquinoxFormatters.fullDate(first, locale: try XCTUnwrap(state.displayCalendar.locale))
        let firstButton = try XCTUnwrap(button(firstLabel, in: picker))
        XCTAssertTrue((firstButton.accessibilityValue?() as String?)?.contains(todayLabel) == true)
        let previousEnd = EquinoxFormatters.fullDate(first.addingDays(1), locale: try XCTUnwrap(state.displayCalendar.locale))
        XCTAssertEqual(button(endLabel, in: view)?.accessibilityValue?() as String?, previousEnd)
        XCTAssertEqual(button(todayLabel, in: picker)?.accessibilityPerformPress?(), true)
        try await waitUntil("Today applies the new local day without saving the draft") {
            !popover.isVisible && button(endLabel, in: view)?.accessibilityValue?() as String? == firstLabel
        }
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
    }

    func testSkippedRepeatEndIsMarkedUntilTheUserChoosesAnExistingDay() async throws {
        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        defer { context.cleanUp() }
        let state = context.appState
        let first = CalendarDate(year: 2011, monthIndex: 11, day: 28)
        context.showWorkEvents([], on: first)
        await context.finishInitialization()
        let origin = Calendar.equinoxGregorian(timeZone: .gmt)
        let start = first.date(in: origin).addingTimeInterval(12 * 3600)
        var form = NewEventFormState(dates: (start, start.addingTimeInterval(3600)), calendar: origin)
        form.title = "Daily visit"
        form.recurrenceIndex = 1
        form.recurrenceEndIndex = 1
        form.recurrenceEndDay = first.addingDays(2)
        state.collapseNewEvent(form)
        state.presentNewEvent(on: first)

        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 750),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func button(_ label: String, in owner: NSView) throws -> AnyObject {
            try XCTUnwrap(accessibilityDescendants(of: owner).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label }, label)
        }
        func showsDateError() -> Bool {
            let message = CalendarStoreError.skippedDate.localizedDescription
            return accessibilityDescendants(of: view).contains {
                $0.accessibilityLabel?() == message || ($0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == message)
            }
        }
        let add = String(localized: "Add", bundle: .equinox)
        XCTAssertEqual(try button(add, in: view).isAccessibilityEnabled?(), false)
        XCTAssertTrue(showsDateError(), "The repeat end is the only date that does not exist in this time zone")
        let end = try button(String(localized: "End date", bundle: .equinox), in: view)
        let frame = try XCTUnwrap(end.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("Repeat end calendar opened") { window.childWindows?.contains(where: \.isVisible) == true }
        let popover = try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
        try await waitForLayout(popover)
        let newDay = first.addingDays(3)
        let corrected = EquinoxFormatters.fullDate(newDay, locale: try XCTUnwrap(state.displayCalendar.locale))
        XCTAssertEqual(try button(corrected, in: XCTUnwrap(popover.contentView)).accessibilityPerformPress?(), true)
        try await waitUntil("Corrected repeat end closes the picker") { !popover.isVisible }
        try await waitForLayout(window)
        XCTAssertFalse(showsDateError())
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        XCTAssertEqual(try button(add, in: view).isAccessibilityEnabled?(), true)
        XCTAssertEqual(try button(add, in: view).accessibilityPerformPress?(), true)
        try await waitUntil("One corrected recurring event saved") { context.store.createdDrafts.count == 1 }
        XCTAssertEqual(context.store.createdDrafts.first?.recurrence?.endDate, newDay.addingDays(1).date(in: state.calendar).addingTimeInterval(-1))
    }

    func testResumedAllDayDraftKeepsItsDatesAndRepeatLimitInAnotherTimeZone() async throws {
        let origin = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "Europe/Moscow")))
        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        defer { context.cleanUp() }
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        await context.finishInitialization()
        let state = context.appState
        let first = CalendarDate(year: 2028, monthIndex: 2, day: 15)
        let last = first.addingDays(2)
        let limit = last.addingDays(7)
        var form = NewEventFormState(dates: (first.date(in: origin).addingTimeInterval(3600),
                                              last.date(in: origin).addingTimeInterval(7200)))
        form.title = "Trip"
        form.setAllDay(true, calendar: origin)
        form.recurrenceIndex = 1
        form.recurrenceEndIndex = 1
        form.recurrenceEndDay = limit
        state.collapseNewEvent(form)
        state.presentNewEvent(on: state.events.todayDate)
        XCTAssertEqual(state.panel.newEventInitialDate, first)

        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics)
            .environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 750),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        if let editor = window.fieldEditor(true, for: nil) { disableAutomaticTextServices(in: editor) }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let fields = [(String(localized: "Starts", bundle: .equinox), first),
                      (String(localized: "Ends", bundle: .equinox), last),
                      (String(localized: "End date", bundle: .equinox), limit)]
        for (label, day) in fields {
            let button = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
            }, label)
            XCTAssertEqual(button.accessibilityValue?() as String?,
                           EquinoxFormatters.fullDate(day, locale: state.displayCalendar.locale ?? EquinoxFormatters.appLocale))
        }
        let add = String(localized: "Add", bundle: .equinox)
        let button = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == add })
        let frame = try XCTUnwrap(button.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("All-day draft submitted to the selected calendar") { context.store.createdDrafts.count == 1 }
        let submitted = try XCTUnwrap(context.store.createdDrafts.first)
        XCTAssertTrue(submitted.isAllDay)
        XCTAssertEqual(submitted.startDate, first.date(in: state.calendar))
        XCTAssertEqual(submitted.endDate, last.addingDays(1).date(in: state.calendar))
        XCTAssertEqual(submitted.recurrence?.endDate, limit.addingDays(1).date(in: state.calendar).addingTimeInterval(-1))
    }

    func testNewEventFormSubmitsTheEnteredDraftAndClosesOnSuccess() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let entries = ["personal", "work"].map { identifier in
            CalendarListEntry.calendar(SelectableCalendar(
                id: identifier, title: identifier, sourceTitle: "QA", isSelected: true,
                colorRed: 0.2, colorGreen: 0.5, colorBlue: 0.8, colorAlpha: 1,
                allowsContentModifications: true
            ))
        }
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized) }
        await context.finishInitialization()
        let state = context.appState
        let selectedDay = CalendarDate(year: 2026, monthIndex: 8, day: 14)
        state.panel.newEventInitialDate = selectedDay
        state.panel.isNewEventSheetPresented = true
        state.preferences.sizePreference = SizePreference.medium.rawValue
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = draftPanel(for: state)
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth + metrics.panelWidth, height: 750),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        try await waitUntil("New event title receives focus") {
            (window.firstResponder as? NSTextView)?.isFieldEditor == true
        }
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        disableAutomaticTextServices(in: editor)
        XCTAssertTrue(editor.string.isEmpty)
        let confirm = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertFalse(window.performKeyEquivalent(with: confirm), "An empty title must disable Add")
        editor.insertText("  Audit event  ", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForLayout(window)

        XCTAssertFalse(window.performKeyEquivalent(with: confirm), "The form must wait for a writable destination")
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        XCTAssertTrue(state.panel.isNewEventSheetPresented)
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: entries) }
        await state.refreshCalendarAccessStatus()
        try await waitForLayout(window)

        var finishSave: CheckedContinuation<Void, Never>?
        defer { finishSave?.resume() }
        context.store.onCreate = { _ in
            await withCheckedContinuation { finishSave = $0 }
        }
        let closeButton = NSPoint(
            x: metrics.sheetWidth - EquinoxDesign.panelPadding - metrics.toolbarButtonSize / 2,
            y: window.contentLayoutRect.height - EquinoxDesign.panelPadding - metrics.toolbarButtonSize / 2
        )
        // Hold the discard button, submit with Return, then release the button.
        try click(at: closeButton, in: window) {
            XCTAssertTrue(window.performKeyEquivalent(with: confirm))
        }
        XCTAssertTrue(state.panel.isNewEventSheetPresented, "A discard released after Return must keep the saving draft open")
        try await waitUntil("Save is pending") { finishSave != nil }
        finishSave?.resume()
        finishSave = nil
        try await waitUntil("Successful save closes the event form") {
            !state.panel.isNewEventSheetPresented && context.store.createdDrafts.count == 1
        }
        let draft = try XCTUnwrap(context.store.createdDrafts.first)
        XCTAssertEqual(draft.title, "Audit event")
        XCTAssertEqual(draft.calendarIdentifier, "work", "Use the default writable calendar, not the first entry")
        XCTAssertEqual(CalendarDate(date: draft.startDate, calendar: state.calendar), selectedDay)
        XCTAssertEqual(draft.endDate.timeIntervalSince(draft.startDate), 3600)
        XCTAssertFalse(draft.isAllDay)
        XCTAssertEqual(draft.location, "")
        XCTAssertNil(draft.url)
        XCTAssertNil(draft.notes)
        XCTAssertNil(draft.recurrence)
        XCTAssertNil(draft.alertOffset)
        XCTAssertNil(state.panel.newEventInitialDate)
        XCTAssertEqual(context.store.operations, ["create", "refetch"])
    }

    func testRestoredDraftShowsSchedulingChoicesAndFocusesAnInvalidLink() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        context.showWorkEvents([], on: state.events.todayDate)
        await context.finishInitialization()
        var draft = NewEventFormState(dates: (context.now, context.now.addingTimeInterval(3600)))
        draft.title = "Weekly planning"
        draft.location = "Studio"
        draft.notes = "Bring mockups"
        draft.recurrenceIndex = 2
        draft.alertIndex = 4
        draft.urlString = "relative/meeting"
        state.collapseNewEvent(draft)
        state.presentNewEvent(on: state.events.todayDate)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics)
            .environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 650),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let repeatLabel = String(localized: "Repeat", bundle: .equinox)
        let reminderLabel = String(localized: "Alert", bundle: .equinox)
        for (label, choice) in [(reminderLabel, String(localized: "15 minutes before", bundle: .equinox)),
                                (repeatLabel, String(localized: "Every Week", bundle: .equinox))] {
            let picker = try XCTUnwrap(formPicker(titled: label, in: view), label)
            XCTAssertEqual(picker.accessibilityValue?() as String?, choice)
        }
        let submit = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(window.performKeyEquivalent(with: submit))
        try await waitUntil("An invalid link opens in the field editor") {
            (window.firstResponder as? NSTextView)?.string == draft.urlString
        }
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        let message = CalendarStoreError.invalidURL.localizedDescription
        func showsLinkError() -> Bool {
            accessibilityDescendants(of: view).contains {
                $0.accessibilityLabel?() == message ||
                    ($0.accessibilityRole?() == .staticText && ($0.accessibilityValue?() as String?) == message)
            }
        }
        XCTAssertTrue(showsLinkError())
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertGreaterThan(editor.visibleRect.height, 0)
        disableAutomaticTextServices(in: editor)
        let corrected = "https://example.com/meeting"
        editor.insertText(corrected, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        try await waitForLayout(window)
        XCTAssertFalse(showsLinkError())
        let disclosure = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .disclosureTriangle })
        let frame = try XCTUnwrap(disclosure.accessibilityFrame?())
        let rowY = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)).y
        try click(at: NSPoint(x: metrics.sheetWidth - 2 * ModalDesign.contentPadding, y: rowY), in: window)
        try await waitUntil("Clicking the trailing area collapses the fields and shows their contents") {
            accessibilityDescendants(of: view).contains {
                guard $0.accessibilityRole?() == .disclosureTriangle, let summary = $0.accessibilityLabel?() else { return false }
                return summary.contains(draft.location) && summary.contains(corrected) && summary.contains(draft.notes)
            }
        }
        XCTAssertTrue(window.performKeyEquivalent(with: submit))
        try await waitUntil("One corrected meeting saves") { !state.panel.isNewEventSheetPresented }
        XCTAssertEqual(context.store.createdDrafts.count, 1)
        let saved = try XCTUnwrap(context.store.createdDrafts.first)
        XCTAssertEqual(saved.url?.absoluteString, corrected)
        XCTAssertEqual(saved.location, draft.location)
        XCTAssertEqual(saved.notes, draft.notes)
        XCTAssertEqual(saved.recurrence?.frequency, .weekly)
        XCTAssertEqual(saved.alertOffset, -15 * 60)
    }

    func testDurationMenuKeepsTheCustomEndAndCanScheduleAcrossARepeatedHour() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T08:45:00Z"))
        let context = try CalendarTestContext(now: start, timeZone: zone)
        defer { context.cleanUp() }
        let state = context.appState
        context.showWorkEvents([], on: state.events.todayDate)
        await context.finishInitialization()
        var draft = NewEventFormState(dates: (start, start.addingTimeInterval(7 * 60)))
        draft.title = "Night shift"
        state.collapseNewEvent(draft)
        state.presentNewEvent(on: state.events.todayDate)

        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics).environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 650),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        let end = start.addingTimeInterval(30 * 60) // 01:45 PDT to 01:15 PST.
        let label = String(localized: "Duration", bundle: .equinox)
        func chooser() -> AnyObject? {
            formPicker(titled: label, in: view)
        }
        func duration(until date: Date) throws -> String {
            try XCTUnwrap(EquinoxFormatters.eventDuration(from: start, to: date, isAllDay: false, calendar: state.calendar))
        }
        let custom = try duration(until: draft.endDate)
        let halfHour = try duration(until: end)
        XCTAssertEqual(chooser()?.accessibilityValue?() as String?, custom)
        let menu = try await openDurationMenu(try XCTUnwrap(chooser()), in: window)
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), [custom])
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == halfHour }))
        try await waitForLayout(window)
        XCTAssertEqual(chooser()?.accessibilityValue?() as String?, halfHour)
        let nodes = accessibilityDescendants(of: view)
        let offsets = try XCTUnwrap(EquinoxFormatters.clockChangeOffsets(from: start, to: end, timeZone: zone))
        for offset in [offsets.start, offsets.end] {
            XCTAssertTrue(nodes.contains { $0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == offset })
        }
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        let submit = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(window.performKeyEquivalent(with: submit))
        try await waitUntil("The timed event is saved") { !state.panel.isNewEventSheetPresented }
        XCTAssertEqual(context.store.createdDrafts.map(\.startDate), [start])
        XCTAssertEqual(context.store.createdDrafts.map(\.endDate), [end])
    }

    func testInvalidTimedDraftCanBeCorrectedToASingleAllDayEvent() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let limit = CalendarDate.maximumSupported.addingDays(1).date(in: calendar)
        let context = try CalendarTestContext(now: limit.addingTimeInterval(-15 * 60))
        defer { context.cleanUp() }
        context.showWorkEvents([], on: context.appState.events.todayDate)
        await context.finishInitialization()
        let state = context.appState
        let metrics = SizeMetrics.metrics(for: .small)
        var draft = NewEventFormState(dates: (context.now, context.now))
        draft.title = "Team day"
        state.collapseNewEvent(draft)
        state.presentNewEvent(on: state.events.todayDate)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 650),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func displayedText() -> [String] {
            let nodes = accessibilityDescendants(of: view)
            let values = nodes.filter { $0.accessibilityRole?() == .staticText }
                .compactMap { $0.accessibilityValue?() as String? }
            return nodes.compactMap { $0.accessibilityLabel?() } + values
        }
        let error = String(localized: "Choose an end after the start.", bundle: .equinox)
        let durationLabel = String(localized: "Duration", bundle: .equinox)
        func durationPicker() -> AnyObject? {
            formPicker(titled: durationLabel, in: view)
        }
        XCTAssertEqual(durationPicker()?.accessibilityValue?() as String?, String(localized: "Choose…", bundle: .equinox))
        // Cancelling a mouse-tracked menu can consume the synthetic mouse-up for the switch below.
        // Open this menu through accessibility. The custom-duration test exercises its mouse target.
        let menu = try await openDurationMenu(try XCTUnwrap(durationPicker()), in: window, viaAccessibility: true)
        let lastInterval = try XCTUnwrap(EquinoxFormatters.eventDuration(from: context.now, to: limit, isAllDay: false, calendar: calendar))
        XCTAssertEqual(menu.items.filter(\.isEnabled).map(\.title), [lastInterval])
        XCTAssertTrue(displayedText().contains(error))
        let submit = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertFalse(window.performKeyEquivalent(with: submit))
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        let allDay = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .checkBox })
        let frame = try XCTUnwrap(allDay.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitForLayout(window)
        XCTAssertFalse(displayedText().contains(error))
        XCTAssertNil(durationPicker())
        let day = state.calendar.startOfDay(for: context.now)
        let next = try XCTUnwrap(state.calendar.date(byAdding: .day, value: 1, to: day))
        let duration = try XCTUnwrap(EquinoxFormatters.eventDuration(from: day, to: next, isAllDay: true, calendar: state.calendar))
        XCTAssertTrue(displayedText().contains { $0.contains(duration) })
        XCTAssertTrue(window.performKeyEquivalent(with: submit))
        try await waitUntil("Valid all-day event is saved") { !state.panel.isNewEventSheetPresented }
        XCTAssertEqual(context.store.createdDrafts.map(\.startDate), [day])
        XCTAssertEqual(context.store.createdDrafts.map(\.endDate), [next])
        XCTAssertEqual(context.store.createdDrafts.map(\.isAllDay), [true])
    }

    func testUnconfirmedSaveRequiresExplicitRetryAfterCollapsingTheDraft() async throws {
        let language = EquinoxLocalization.shared.language
        defer { EquinoxLocalization.shared.select(language) }
        let context = try CalendarTestContext(localization: .shared)
        defer { context.cleanUp() }
        let restore = enableManualAccessibility()
        defer { restore() }
        context.appState.preferences.language = .english
        let calendar = SelectableCalendar(id: "work", title: "QA", sourceTitle: "QA", isSelected: true,
                                         colorRed: 0, colorGreen: 0, colorBlue: 0, colorAlpha: 1,
                                         allowsContentModifications: true)
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: [.calendar(calendar)]) }
        await context.finishInitialization()
        let state = context.appState
        var form = NewEventFormState(dates: (context.now, context.now.addingTimeInterval(3_600)))
        form.title = "Unconfirmed fixture"
        state.panel.collapsedNewEvent = form
        let metrics = SizeMetrics.metrics(for: .small)
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 700),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.orderOut(nil); window.contentView = nil }
        func openDraft() async throws {
            state.presentNewEvent(on: state.events.selectedDate)
            window.contentView = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics))
            window.makeKeyAndOrderFront(nil)
            try await waitForLayout(window)
        }
        func key(_ characters: String, code: UInt16) throws -> Bool {
            window.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
        }
        context.store.createError = .saveUnconfirmed
        try await openDraft()
        XCTAssertTrue(try key("\r", code: 36))
        // Deliver both shortcuts before SwiftUI updates the disabled buttons.
        _ = try key("\u{1b}", code: 53)
        XCTAssertTrue(state.panel.isNewEventSheetPresented, "Escape must keep the saving draft open")
        try await waitUntil("The unconfirmed write triggers a read") {
            context.store.operations.contains("refetch")
        }
        try await waitForLayout(window)
        XCTAssertFalse(try key("\r", code: 36))
        XCTAssertTrue(try key("\u{1b}", code: 53))
        XCTAssertEqual(state.panel.collapsedNewEvent?.requiresSaveVerification, true)
        window.contentView = nil
        try await openDraft()
        XCTAssertFalse(try key("\r", code: 36))
        XCTAssertEqual(context.store.createdDrafts.count, 1)
        context.store.createError = .readOnlyCalendar
        // The retry action sits immediately above the form. Locate it relative to the
        // actual scroll view so translated warnings may wrap to a different height.
        let scroll = try XCTUnwrap(window.contentView.flatMap { firstScrollView(in: $0) })
        let frame = scroll.convert(scroll.bounds, to: nil)
        try click(at: NSPoint(x: frame.midX, y: frame.maxY + 2 * EquinoxDesign.spacingSM), in: window)
        try await waitUntil("The user explicitly retried once") { context.store.createdDrafts.count == 2 }
        try await waitForLayout(window)
        XCTAssertTrue(state.panel.isNewEventSheetPresented)
        let content = try XCTUnwrap(window.contentView)
        func showsReadOnlyWarning() -> Bool {
            let message = CalendarStoreError.readOnlyCalendar.localizedDescription
            return accessibilityDescendants(of: content).contains {
                $0.accessibilityLabel?() == message || ($0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == message)
            }
        }
        try await waitUntil("The save rejection is visible in English") { showsReadOnlyWarning() }
        state.preferences.language = .russian
        try await waitUntil("The same save rejection is visible in Russian") { showsReadOnlyWarning() }
        XCTAssertEqual(context.store.createdDrafts.count, 2)
        context.store.createError = nil
        XCTAssertTrue(try key("\r", code: 36), "A definite rejection after verification restores the normal save action")
        try await waitUntil("A new save completes the restored draft") { !state.panel.isNewEventSheetPresented }
        XCTAssertEqual(context.store.createdDrafts.map(\.title), [form.title, form.title, form.title])
    }

    func testDraftCanRequestCalendarAccessWithoutLeavingTheForm() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        await context.finishInitialization()
        let state = context.appState
        let store = context.store
        let initialRequests = store.accessRequestCount
        store.readSnapshot = { StubCalendarEventStore.snapshot(status: .notDetermined) }
        await state.refreshCalendarAccessStatus()
        state.presentNewEvent(on: state.events.selectedDate)
        let metrics = SizeMetrics.metrics(for: .small)
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 600),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics)
            .environment(\.autocorrectionDisabled, true))
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        disableAutomaticTextServices(in: editor)
        editor.insertText("Draft awaiting access", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForLayout(window)

        let confirm = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertFalse(window.performKeyEquivalent(with: confirm))
        XCTAssertEqual(store.accessRequestCount, initialRequests)
        store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: CalendarTestContext.workCalendarEntries) }
        let content = try XCTUnwrap(window.contentView)
        let button = try XCTUnwrap(accessibilityDescendants(of: content).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == String(localized: "Continue", bundle: .equinox)
        })
        let frame = try XCTUnwrap(button.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("Request completes inside the active draft") {
            store.accessRequestCount == initialRequests + 1 && state.events.calendarAccessStatus == .authorized
        }
        try await waitForLayout(window)
        XCTAssertTrue(state.panel.isNewEventSheetPresented)
        XCTAssertTrue(store.createdDrafts.isEmpty)
        XCTAssertTrue(window.performKeyEquivalent(with: confirm))
        try await waitUntil("The original draft saves") { !state.panel.isNewEventSheetPresented }
        XCTAssertEqual(store.createdDrafts.map(\.title), ["Draft awaiting access"])
    }

    func testSmallDraftExplainsLimitedAccessAboveBothActions() async throws {
        let restore = enableManualAccessibility()
        defer { restore() }
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let store = context.store
        store.readSnapshot = { StubCalendarEventStore.snapshot(status: .writeOnly) }
        await state.waitForInitialization()
        state.presentNewEvent(on: state.events.selectedDate)

        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics)
            .environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: EquinoxDesign.panelDefaultHeight),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        let scroll = try XCTUnwrap(firstScrollView(in: view))
        let visible = window.convertToScreen(scroll.convert(scroll.bounds, to: nil))
        let nodes = accessibilityDescendants(of: view)
        func frame(_ role: NSAccessibility.Role, _ text: String) throws -> NSRect {
            let node = try XCTUnwrap(nodes.first {
                $0.accessibilityRole?() == role && ($0.accessibilityLabel?() == text || $0.accessibilityValue?() as String? == text)
            }, text)
            let bounds = try XCTUnwrap(node.accessibilityFrame?())
            XCTAssertTrue(visible.contains(bounds), text)
            return bounds
        }
        let heading = try frame(NSAccessibility.Role(rawValue: "AXHeading"), CalendarAccessStatus.writeOnly.localizedLabel)
        let explanation = try frame(.staticText, String(localized: "To see your schedule and choose a calendar for new events, allow Full Access.",
                                                        bundle: .equinox))
        let request = try frame(.button, String(localized: "Request Full Access", bundle: .equinox))
        let settings = try frame(.button, String(localized: "Open System Settings", bundle: .equinox))
        XCTAssertGreaterThanOrEqual(heading.minY, explanation.maxY)
        XCTAssertGreaterThan(explanation.minY, request.maxY)
        XCTAssertGreaterThan(request.minY, settings.maxY)
        XCTAssertEqual(store.accessRequestCount, 0)
        store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: CalendarTestContext.workCalendarEntries) }
        try click(at: window.convertPoint(fromScreen: NSPoint(x: request.midX, y: request.midY)), in: window)
        try await waitUntil("A single click upgrades access without submitting the draft") {
            state.events.calendarAccessStatus == .authorized
        }
        XCTAssertEqual(store.accessRequestCount, 1)
        XCTAssertTrue(state.panel.isNewEventSheetPresented)
        XCTAssertTrue(store.createdDrafts.isEmpty)
    }

    func testAddEventsOnlyOffersAnExplicitFullAccessRequest() async throws {
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let store = context.store
        let limited = CalendarAccessMapping.guiStatus(for: .writeOnly)
        store.readSnapshot = { StubCalendarEventStore.snapshot(status: limited) }
        let state = context.appState
        await state.waitForInitialization()
        XCTAssertEqual(state.events.calendarAccessStatus, limited)
        let view = NSHostingView(rootView: CalendarAccessNotice(appState: state))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: SizeMetrics.metrics(for: .small).panelWidth, height: 300),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func button(_ title: String) -> AnyObject? {
            accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == title }
        }
        let request = String(localized: "Request Full Access", bundle: .equinox)
        let settings = String(localized: "Open System Settings", bundle: .equinox)
        XCTAssertNotNil(button(settings))
        XCTAssertEqual(store.accessRequestCount, 0)
        store.accessGranted = false
        let snapshots = store.snapshotCount
        let upgrade = try XCTUnwrap(button(request))
        XCTAssertEqual(upgrade.accessibilityPerformPress?(), true)
        try await waitUntil("A declined upgrade refreshes access") {
            store.accessRequestCount == 1 && store.snapshotCount > snapshots
        }
        XCTAssertFalse(state.events.calendarAccessStatus.isAuthorized)
        XCTAssertNotNil(button(settings))
        store.accessGranted = true
        store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized) }
        XCTAssertEqual(try XCTUnwrap(button(request)).accessibilityPerformPress?(), true)
        try await waitUntil("The user can upgrade Add Events Only to Full Access") {
            store.accessRequestCount == 2 && state.events.calendarAccessStatus.isAuthorized
        }
    }

    func testWritableCalendarFormAcrossSizesAndThemes() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let entries: [CalendarListEntry] = [.source("QA"), .calendar(SelectableCalendar(
            id: "work", title: "Рабочий календарь команды — Release planning and product development",
            sourceTitle: "QA", isSelected: true,
            colorRed: 0.2, colorGreen: 0.5, colorBlue: 0.8, colorAlpha: 1,
            allowsContentModifications: true
        ))]
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: entries) }
        await context.finishInitialization()
        let state = context.appState
        var draft = NewEventFormState(dates: state.smartDefaultEventDates(), calendar: state.calendar)
        draft.isDetailsExpanded = true
        draft.notes = "Agenda\nОбсуждение итогов недели и планов на следующий спринт.\nOne\nTwo\nThree\nFour\nFive"
        state.collapseNewEvent(draft)
        state.presentNewEvent(on: state.events.todayDate)
        for size in SizePreference.allCases {
            context.appState.preferences.sizePreference = size.rawValue
            let metrics = SizeMetrics.metrics(for: size)
            for scheme in [ColorScheme.light, .dark] {
                try await check(MainPanelView(appState: context.appState)
                    .environment(\.colorScheme, scheme),
                    width: metrics.panelWidth + metrics.sheetWidth, height: 850, scheme: scheme,
                    name: "writable-form-\(size)-\(scheme)")
            }
        }
    }

    func testWritableCalendarReplacementWhileFormRemainsOpen() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.panel.isNewEventSheetPresented = true
        state.preferences.sizePreference = SizePreference.medium.rawValue
        let metrics = SizeMetrics.metrics(for: .medium)
        let width = metrics.panelWidth + metrics.sheetWidth
        let view = NSHostingView(rootView: MainPanelView(appState: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 850),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        defer { window.contentView = nil }
        for identifiers in [["work"], ["work", "personal"], ["personal"], [], ["work"]] {
            let entries = identifiers.map { id in
                CalendarListEntry.calendar(SelectableCalendar(
                    id: id, title: id, sourceTitle: "QA", isSelected: true,
                    colorRed: 0.2, colorGreen: 0.5, colorBlue: 0.8, colorAlpha: 1,
                    allowsContentModifications: true
                ))
            }
            context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: entries) }
            await state.events.syncFromCalendarStore()
            view.layoutSubtreeIfNeeded()
            try await waitForLayout(window)
            view.layoutSubtreeIfNeeded()
            XCTAssertTrue(state.panel.isNewEventSheetPresented)
            XCTAssertLessThanOrEqual(view.fittingSize.width, width + 1)
            XCTAssertLessThanOrEqual(view.fittingSize.height, 851)
        }
        // scripts/test.sh also rejects SwiftUI's invalid-picker-selection diagnostic.
    }

    func testEventInspectorTracksTheWholeTimedOccurrenceFromAnAllDaySlot() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let day = CalendarDate(year: 2026, monthIndex: 11, day: 10)
        let midnight = day.date(in: calendar)
        let start = midnight.addingTimeInterval(23 * 3600)
        let end = day.addingDays(2).date(in: calendar).addingTimeInterval(2 * 3600)
        var instant = start.addingTimeInterval(-15 * 60)
        let context = try CalendarTestContext(clock: { instant })
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let fields = EventKitEventFields(eventIdentifier: "trip", calendarItemIdentifier: "trip", title: "Night train",
            location: nil, notes: nil, url: nil, startDate: start, endDate: end, isAllDay: false,
            calendarIdentifier: "work", calendarTitle: "Work", isRecurring: false,
            allowsContentModifications: true, participationRawValue: nil)
        let slots = layoutEventDaySlots(event: EventLayoutInput(startDate: start, endDate: end, isAllDay: false),
            rangeStart: midnight, rangeEnd: day.addingDays(3).date(in: calendar), calendar: calendar)
        let middle = try XCTUnwrap(slots.first(where: \.displaysAsAllDay))
        let trip = DayEventMapping.dayEvent(from: fields, calendarColorComponents: (0.2, 0.5, 0.8, 1),
                                            slot: middle, joinURL: nil)

        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: EventDetailView(appState: state, event: trip, metrics: metrics))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: EquinoxDesign.panelDefaultHeight),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        let when = String(localized: "When", bundle: .equinox)
        func expectSchedule(_ event: DayEvent, timing: String? = nil) async throws {
            let duration = EquinoxFormatters.eventDurationLabel(for: event, calendar: calendar)
            let length = duration.map { event.isEventAllDay ? $0 : String(format: String(localized: "%@ total", bundle: .equinox), $0) }
            let expected = [EquinoxFormatters.eventInterval(for: event, calendar: calendar), timing, length]
                .compactMap { $0 }.joined(separator: ", ")
            try await waitUntil("Inspector schedule: \(expected)") {
                let info = accessibilityDescendants(of: view).first { $0.accessibilityLabel?() == when }
                return info?.accessibilityValue?() as String? == expected
            }
        }

        try await expectSchedule(trip, timing: XCTUnwrap(EquinoxFormatters.relativeTime(until: start, from: instant, calendar: calendar)))
        for time in [start, end.addingTimeInterval(-15 * 60)] {
            instant = time
            state.events.refreshTodayAndMeetingIndicator()
            try await expectSchedule(trip, timing: XCTUnwrap(EquinoxFormatters.timeRemaining(until: end, from: time, calendar: calendar)))
        }
        instant = end
        state.events.refreshTodayAndMeetingIndicator()
        try await expectSchedule(trip)
        for event in [
            context.event(start: midnight, end: day.addingDays(3).date(in: calendar), isAllDay: true, isRecurring: false),
            context.event(start: instant, isRecurring: false, participationStatus: .declined),
            context.event(start: instant, end: instant, isRecurring: false)
        ] {
            view.rootView = EventDetailView(appState: state, event: event, metrics: metrics)
            try await expectSchedule(event)
        }
    }

    func testLongEventTitleExpandsAndCollapsesInPlace() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let event = context.event(start: context.now, title: String(repeating: "Design review and planning. ", count: 8))
        let metrics = SizeMetrics.metrics(for: .small)
        let width = metrics.sheetWidth - 2 * ModalDesign.contentPadding
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let view = NSHostingView(rootView: EventDetailHeroHeader(event: event, calendar: context.appState.calendar,
                                                                 now: context.now, metrics: metrics)
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: EquinoxDesign.panelDefaultHeight),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let collapsedHeight = view.fittingSize.height
        func clickTitleControl(_ label: String) throws {
            let control = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
            }, label)
            let frame = try XCTUnwrap(control.accessibilityFrame?())
            try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        }

        try clickTitleControl(String(localized: "Show full title", bundle: .equinox))
        try await waitForLayout(window)
        XCTAssertGreaterThan(view.fittingSize.height - collapsedHeight, 3 * metrics.calendarTitleFontSize)
        try clickTitleControl(String(localized: "Collapse title", bundle: .equinox))
        try await waitForLayout(window)
        XCTAssertEqual(view.fittingSize.height, collapsedHeight, accuracy: 1)
    }

    func testEventMaterialsKeepWebLinksActionableAndNotesSelectable() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let page = try XCTUnwrap(URL(string: "https://studio.example.com/issues/winter?ref=calendar#review"))
        let event = context.event(start: context.now, url: page, joinURL: nil)
        let address = "studio.example.com/plan"
        let document = try XCTUnwrap(URL(string: "https://studio.example.com/doc?id=7#p2"))
        let notes = "👩🏽‍💻 План: \(address).\n\(document.absoluteString)\n\n**Черновик** · file:///tmp/local · team@example.com"
        var opened: [URL] = []
        let content = VStack(alignment: .leading) {
            EventDetailMetadataCard(event: event)
            EventDetailNotesCard(notes: notes)
        }
        let view = NSHostingView(rootView: content
            .environment(\.openURL, OpenURLAction { url in
                opened.append(url)
                return .handled
            })
            .padding(ModalDesign.contentPadding)
            .frame(width: SizeMetrics.metrics(for: .small).sheetWidth))
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        let elements = accessibilityDescendants(of: view)
        let text = try XCTUnwrap(elements.compactMap { $0 as? NSTextView }.first)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(window.makeFirstResponder(text))
        text.selectAll(nil)
        XCTAssertEqual(text.selectedRange(), NSRange(notes.startIndex..., in: notes))
        XCTAssertTrue(text.writeSelection(to: pasteboard, types: text.writablePasteboardTypes))
        XCTAssertEqual(pasteboard.string(forType: .string), notes)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        let links = elements.filter { $0.accessibilityRole?() == .link }
        XCTAssertEqual(links.count, 3)
        let plan = try XCTUnwrap(links.first { $0.accessibilityLabel?() == address })
        _ = plan.accessibilityPerformPress?()
        try await waitUntil("Opening the link inside a sentence") { opened.count == 1 }
        XCTAssertEqual(opened.first?.host(), "studio.example.com")
        XCTAssertEqual(opened.first?.path(), "/plan")
        let link = try XCTUnwrap(links.first { $0.accessibilityLabel?() == document.absoluteString })
        let frame = try XCTUnwrap(link.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("Clicking the document opens its complete URL") { opened.count == 2 }
        XCTAssertEqual(opened.last, document)

        let pageLink = try XCTUnwrap(links.first { $0.accessibilityLabel?() == "studio.example.com/issues/winter" })
        _ = pageLink.accessibilityPerformPress?()
        try await waitUntil("Opening the event page preserves its query and fragment") { opened.count == 3 }
        XCTAssertEqual(opened.last, page)
    }

    func testDocumentLinkOpensAndCopiesTheOriginalInvitationURL() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let url = try XCTUnwrap(URL(string: "https://studio.example.com/files/Autumn%20layout.pdf?source=invite#page=5"))
        let event = context.event(start: context.now, url: url, joinURL: nil)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let restore = enableManualAccessibility()
        defer { restore() }
        var opened: [URL] = []
        let view = NSHostingView(rootView: EventDetailMetadataCard(event: event, pasteboard: pasteboard)
            .environment(\.openURL, OpenURLAction { opened.append($0); return .handled })
            .padding(ModalDesign.contentPadding)
            .frame(width: SizeMetrics.metrics(for: .small).sheetWidth))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let links = accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == .link }
        XCTAssertEqual(links.count, 1)
        let link = try XCTUnwrap(links.first)
        XCTAssertEqual(link.accessibilityLabel?(), "Autumn layout.pdf, studio.example.com")
        let rect = try XCTUnwrap(link.accessibilityFrame?())
        let point = window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
        try click(at: point, in: window)
        try await waitUntil("A document click keeps its query and page number") { opened == [url] }
        let menu = try contextMenu(at: point, in: view, window: window)
        let copy = String(localized: "Copy Link", bundle: .equinox)
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == copy }))
        try await waitUntil("Copy Link keeps the complete document URL") { pasteboard.string(forType: .string) == url.absoluteString }
        XCTAssertEqual(opened, [url])
    }

    func testMapLocationOpensAndCopiesTheCompleteInvitationURL() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let source = try XCTUnwrap(URL(string: "https://maps.apple.com/place?name=Studio&address=South+Street+12#entrance"))
        let street = "17 West 17th Street, New York, NY 10011"
        let written = "Studio\n\(street)"
        var maps = try XCTUnwrap(URLComponents(string: "https://maps.apple.com/place"))
        maps.queryItems = [URLQueryItem(name: "address", value: street)]
        let addressLink = try XCTUnwrap(maps.url)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let restore = enableManualAccessibility()
        defer { restore() }
        for (field, address, destination) in [(source.absoluteString, "South Street 12", source), (written, street, addressLink)] {
            let event = context.event(start: context.now, location: field, url: destination, joinURL: nil)
            var opened: [URL] = []
            let view = NSHostingView(rootView: EventDetailMetadataCard(event: event, pasteboard: pasteboard)
                .environment(\.openURL, OpenURLAction { opened.append($0); return .handled })
                .padding(ModalDesign.contentPadding)
                .frame(width: SizeMetrics.metrics(for: .small).sheetWidth))
            let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.orderOut(nil); window.contentView = nil }
            window.makeKeyAndOrderFront(nil)
            try await waitForLayout(window)

            let links = accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == .link }
            XCTAssertEqual(links.count, 1)
            let link = try XCTUnwrap(links.first)
            XCTAssertTrue(link.accessibilityLabel?()?.contains("Studio, \(address)") == true)
            XCTAssertEqual(link.accessibilityHelp?(), field == written ? String(localized: "Show in Maps", bundle: .equinox) : source.absoluteString)
            let rect = try XCTUnwrap(link.accessibilityFrame?())
            let point = window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
            try click(at: point, in: window)
            try await waitUntil("Pressing the place opens its map link") { opened == [destination] }
            let menu = try contextMenu(at: point, in: view, window: window)
            var commands = [(String(localized: "Copy Address", bundle: .equinox), address),
                            (String(localized: "Copy Link", bundle: .equinox), destination.absoluteString)]
            if field == written { commands.append((String(localized: "Copy Name and Address", bundle: .equinox), written)) }
            for (command, expected) in commands {
                menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == command }))
                try await waitUntil("Copy \(command)") { pasteboard.string(forType: .string) == expected }
            }
            XCTAssertEqual(opened, [destination])
        }
    }

    func testWrittenVenueMenuSearchesAndCopiesTheFullDirections() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let field = "Ателье № 7\nВход со двора"
        let event = context.event(start: context.now, location: field, joinURL: nil)
        let metrics = SizeMetrics.metrics(for: .small)
        let row = AgendaEventCard(event: event, metrics: metrics, showLocation: true, now: context.now,
                                  calendar: context.appState.calendar, showsCalendarName: false)
        let summary = try renderedText(in: row.frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
        XCTAssertTrue(summary.contains("Ателье"), summary)
        XCTAssertFalse(summary.contains("двора") || summary.contains("…"), summary)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var opened: [URL] = []
        var current: DayEvent? = event
        let view = NSHostingView(rootView: EventDetailMetadataCard(event: event, pasteboard: pasteboard, resolveEvent: { _ in current })
            .environment(\.openURL, OpenURLAction { opened.append($0); return .handled })
            .frame(width: metrics.sheetWidth))
        let restore = enableManualAccessibility()
        defer { restore() }
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let nodes = accessibilityDescendants(of: view)
        let searchTitle = String(localized: "Search in Maps", bundle: .equinox)
        let search = try XCTUnwrap(nodes.first { $0.accessibilityRole?() == .link && $0.accessibilityLabel?() == searchTitle })
        XCTAssertEqual(search.accessibilityValue?() as String?, field)
        let place = try XCTUnwrap(nodes.first { $0.accessibilityLabel?() == String(localized: "Location", bundle: .equinox) })
        XCTAssertEqual(place.accessibilityValue?() as String?, field)
        let rect = try XCTUnwrap(place.accessibilityFrame?())
        let point = window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
        let menu = try contextMenu(at: point, in: view, window: window)
        func choose(_ title: String) throws {
            menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == title }))
        }
        try choose(String(localized: "Copy Location", bundle: .equinox))
        try await waitUntil("Copy keeps both lines of the venue") { pasteboard.string(forType: .string) == field }
        XCTAssertTrue(opened.isEmpty)
        try choose(searchTitle)
        try await waitUntil("An explicit map search opens once") { opened.count == 1 }
        let target = try XCTUnwrap(URLComponents(url: XCTUnwrap(opened.first), resolvingAgainstBaseURL: false))
        XCTAssertEqual(target.host, "maps.apple.com")
        XCTAssertEqual(target.path, "/search")
        XCTAssertEqual(target.queryItems, [URLQueryItem(name: "query", value: "Ателье № 7 Вход со двора")])
        let action = try XCTUnwrap(search.accessibilityFrame?())
        XCTAssertGreaterThanOrEqual(action.minX, rect.maxX, "The map action must leave the venue text selectable")
        XCTAssertGreaterThanOrEqual(action.height, EquinoxDesign.ControlWidth.metadataIcon)
        try click(at: window.convertPoint(fromScreen: NSPoint(x: action.midX, y: action.midY)), in: window)
        try await waitUntil("Clicking the map action opens the same search") { opened.count == 2 }
        _ = search.accessibilityPerformPress?()
        try await waitUntil("The map link supports the accessibility press action") { opened.count == 3 }
        XCTAssertEqual(Set(opened).count, 1)

        current = context.event(start: context.now, location: "Studio B\nEnter on Pine", joinURL: nil)
        try choose(searchTitle)
        try await waitUntil("An open menu searches the revised venue") { opened.count == 4 }
        let revised = try XCTUnwrap(URLComponents(url: XCTUnwrap(opened.last), resolvingAgainstBaseURL: false))
        XCTAssertEqual(revised.queryItems, [URLQueryItem(name: "query", value: "Studio B Enter on Pine")])
        current = nil
        let changeCount = pasteboard.changeCount
        try choose(searchTitle)
        try choose(String(localized: "Copy Location", bundle: .equinox))
        try await waitForLayout(window)
        XCTAssertEqual(opened.count, 4)
        XCTAssertEqual(pasteboard.changeCount, changeCount)
    }

    func testDenseAgendaAndLongNotesFitTheEventDrawer() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let start = day.date(in: state.calendar).addingTimeInterval(9 * 3600)
        let detail = context.event(start: start, title: String(repeating: "Длинное название 👩🏽‍💻 — Planning. ", count: 80),
                                   notes: String(repeating: "Заметки 👩🏽‍💻 e\u{301} / Notes\n", count: 1500))
        let events = [detail] + (1..<1000).map { context.event(start: start.addingTimeInterval(Double($0))) }
        context.showWorkEvents(events, on: day)
        await context.finishInitialization()
        state.selectDate(day)
        let metrics = SizeMetrics.metrics(for: .small)
        state.preferences.sizePreference = SizePreference.small.rawValue
        try await check(MainPanelView(appState: state), width: metrics.panelWidth, height: 850,
                        scheme: .light, name: "dense-agenda-1000")
        state.panel.selectedEvent = detail
        state.panel.isEventDetailPresented = true
        for size in SizePreference.allCases {
            state.preferences.sizePreference = size.rawValue
            let metrics = SizeMetrics.metrics(for: size)
            for scheme in [ColorScheme.light, .dark] {
                try await check(MainPanelView(appState: state).environment(\.colorScheme, scheme),
                                width: metrics.panelWidth + metrics.sheetWidth, height: 850,
                                scheme: scheme, name: "dense-long-notes-\(size)-\(scheme)")
                XCTAssertTrue(state.panel.isEventDetailPresented)
            }
        }
    }

    func testDeletionConfirmationIdentifiesCalendarAndOccurrenceForSameNamedEvents() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let calendar = context.appState.calendar
        let next = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: context.now))
        for recurring in [false, true] {
            for allDay in [false, true] {
                let messages = try [context.now, next].map { date in
                    let event = context.event(start: date, isAllDay: allDay, isRecurring: recurring)
                    let text = try renderedText(in: EventDeletionConfirmation(
                        event: event, calendar: calendar, onConfirm: {}, onCancel: {}
                    ))
                    let interval = EquinoxFormatters.eventInterval(for: event, calendar: calendar)
                        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    XCTAssertTrue(text.contains(interval), text)
                    XCTAssertTrue(text.contains(event.calendarTitle), text)
                    XCTAssertTrue(text.contains(event.title), text)
                    return text
                }
                XCTAssertNotEqual(messages[0], messages[1])
            }
        }
    }

    func testDeletionConfirmationFitsWithLongAndMultilineEventTitles() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        for message in ["Team meeting", String(repeating: "Обсуждение запуска — Planning meeting. ", count: 100),
                        Array(repeating: "A separate line in an imported event title", count: 80).joined(separator: "\n")] {
            for scheme in [ColorScheme.light, .dark] {
                try await check(EventDeletionConfirmation(
                    event: context.event(start: context.now, title: message), calendar: context.appState.calendar,
                    onConfirm: {}, onCancel: {}
                ).environment(\.colorScheme, scheme),
                    width: ModalDesign.confirmWidth, height: EquinoxDesign.panelDefaultHeight,
                    scheme: scheme, name: "delete-confirmation-\(message.count)-\(scheme)")
            }
        }
    }

    func testUntitledEventHasAVisibleNameInAgendaDetailsAndDeletionConfirmation() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let event = context.event(start: context.now, title: " \n\t", joinURL: nil)
        let calendar = context.appState.calendar
        let metrics = SizeMetrics.metrics(for: .small)
        let name = String(localized: "Untitled event", bundle: .equinox)
        let row = AgendaEventCard(event: event, metrics: metrics, showLocation: false, now: context.now, calendar: calendar)
        let header = EventDetailHeroHeader(event: event, calendar: calendar, now: context.now, metrics: metrics)
        let confirmation = EventDeletionConfirmation(event: event, calendar: calendar, onConfirm: {}, onCancel: {})
        XCTAssertTrue(try renderedText(in: row.frame(width: metrics.panelWidth)).contains(name))
        XCTAssertTrue(try renderedText(in: header.frame(width: metrics.sheetWidth)).contains(name))
        XCTAssertTrue(try renderedText(in: confirmation).contains(name))
    }

    func testEventDrawerShortcutsRespectBusyValidationAndDatePickerStates() async throws {
        let metrics = SizeMetrics.metrics(for: .medium)
        let cases = [
            (name: "ready", saving: false, deleting: false, invalid: false, cancelEnabled: true, confirms: 1, cancels: 1),
            (name: "invalid", saving: false, deleting: false, invalid: true, cancelEnabled: true, confirms: 0, cancels: 1),
            (name: "saving", saving: true, deleting: false, invalid: false, cancelEnabled: true, confirms: 0, cancels: 0),
            (name: "deleting", saving: false, deleting: true, invalid: false, cancelEnabled: true, confirms: 0, cancels: 0),
            (name: "date picker", saving: false, deleting: false, invalid: false, cancelEnabled: false, confirms: 1, cancels: 0),
        ]
        for testCase in cases {
            var confirms = 0
            var cancels = 0
            let content = EventDrawerScaffold(
                metrics: metrics, confirmTitle: "Confirm audit",
                confirmDisabled: testCase.invalid, isConfirming: testCase.saving,
                isDestructiveInProgress: testCase.deleting, isCancelShortcutEnabled: testCase.cancelEnabled,
                onCancel: { cancels += 1 }, onConfirm: { confirms += 1 }, header: { Text("Audit drawer") }
            ) { Text("Audit content") }
            let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 300),
                                      styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: content)
            defer { window.orderOut(nil); window.contentView = nil }
            window.makeKeyAndOrderFront(nil)
            try await waitForLayout(window)
            for (characters, keyCode) in [("\r", UInt16(36)), ("\u{1b}", UInt16(53))] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
                _ = window.performKeyEquivalent(with: event)
            }
            XCTAssertEqual(confirms, testCase.confirms, "\(testCase.name): Return")
            XCTAssertEqual(cancels, testCase.cancels, "\(testCase.name): Escape")
        }
    }

    func testDoubleClickingAnAdjacentMonthOpensTheDraftForTheFirstClickedDay() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let metrics = SizeMetrics.metrics(for: .medium)
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.panelWidth, height: 500),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics))
        defer { window.orderOut(nil); window.contentView = nil }
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        window.makeKeyAndOrderFront(nil)
        let content = try XCTUnwrap(window.contentView)
        let february = CalendarDate(year: 2028, monthIndex: 1, day: 15)
        state.preferences.weekStartWeekday = 1
        let cases: [(CalendarDate, CalendarDate)] = [
            (february, february.addingDays(1)), (february, february.addingDays(15)), (february, february.addingDays(-15)),
            (.minimumSupported.addingMonths(1), .minimumSupported.addingDays(30)),
            (.maximumSupported.addingMonths(-1), .maximumSupported.addingDays(-25))
        ]
        for (start, day) in cases {
            state.selectDate(start)
            try await waitForLayout(window)
            let label = EquinoxFormatters.fullDate(day, locale: try XCTUnwrap(state.displayCalendar.locale))
            let cell = try XCTUnwrap(accessibilityDescendants(of: content).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
            })
            let frame = try XCTUnwrap(cell.accessibilityFrame?())
            let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
            try click(at: point, in: window)
            try await waitUntil("First click selects the date immediately") { state.events.selectedDate == day }
            XCTAssertFalse(state.panel.isNewEventSheetPresented)
            try await waitForLayout(window)
            try click(at: point, in: window, count: 2)
            try await waitUntil("Double click opens the event form") { state.panel.isNewEventSheetPresented }
            XCTAssertEqual(state.panel.newEventInitialDate, day)
            XCTAssertEqual(state.events.selectedDate, day)
            state.dismissEventDrawer()
            if start == .minimumSupported.addingMonths(1) {
                state.selectDate(start)
                try await waitForLayout(window)
                try click(at: point, in: window)
                try await waitUntil("Single click reaches January 1583") { state.events.selectedDate == day }
                // This slot now shows December 1582. A separate double click on it must do nothing.
                try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.02))
                try click(at: point, in: window)
                try click(at: point, in: window, count: 2)
                try await waitForLayout(window)
                XCTAssertFalse(state.panel.isNewEventSheetPresented)
                XCTAssertEqual(state.events.selectedDate, day)
            }
        }
    }

    func testRapidClicksOnOppositeSidesOfADayBoundarySelectTheSecondDay() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let first = CalendarDate(year: 2028, monthIndex: 1, day: 15)
        let second = first.addingDays(1)
        state.selectDate(first.addingDays(-1))
        let metrics = SizeMetrics.metrics(for: .medium)
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.panelWidth, height: 500),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics))
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        let restore = enableManualAccessibility()
        defer { restore() }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func cellFrame(_ date: CalendarDate) throws -> NSRect {
            let label = EquinoxFormatters.fullDate(date, locale: try XCTUnwrap(state.displayCalendar.locale))
            let cell = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
            })
            return try XCTUnwrap(cell.accessibilityFrame?())
        }
        let left = try cellFrame(first)
        let right = try cellFrame(second)
        let leftPoint = window.convertPoint(fromScreen: NSPoint(x: left.maxX - 0.5, y: left.midY))
        let rightPoint = window.convertPoint(fromScreen: NSPoint(x: right.minX + 0.5, y: right.midY))
        XCTAssertLessThan(abs(rightPoint.x - leftPoint.x), 4)
        try click(at: leftPoint, in: window)
        try await waitUntil("First cell receives the first press") { state.events.selectedDate == first }
        try click(at: rightPoint, in: window, count: 2)
        try await waitForLayout(window)
        XCTAssertEqual(state.events.selectedDate, second, "The second press belongs to the neighboring day")
        XCTAssertFalse(state.panel.isNewEventSheetPresented, "Opening a draft requires both presses in one cell")
        try click(at: leftPoint, in: window, count: 3)
        try await waitForLayout(window)
        XCTAssertEqual(state.events.selectedDate, first, "A third press back across the boundary selects the first day again")
        XCTAssertFalse(state.panel.isNewEventSheetPresented)
    }

    func testCalendarGridKeyboardNavigationAndEventCreation() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.selectDate(CalendarDate(year: 2024, monthIndex: 1, day: 29))
        let metrics = SizeMetrics.metrics(for: .medium)
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.panelWidth, height: 500),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics))
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let steps: [(characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, expected: CalendarDate)] = [
            ("\u{f703}", 124, [], CalendarDate(year: 2024, monthIndex: 2, day: 1)),
            ("\u{f702}", 123, [], CalendarDate(year: 2024, monthIndex: 1, day: 29)),
            ("\u{f700}", 126, [], CalendarDate(year: 2024, monthIndex: 1, day: 22)),
            ("\u{f701}", 125, [], CalendarDate(year: 2024, monthIndex: 1, day: 29)),
            ("\u{f703}", 124, [.option], CalendarDate(year: 2024, monthIndex: 2, day: 29)),
            ("\u{f702}", 123, [.option], CalendarDate(year: 2024, monthIndex: 1, day: 29)),
            ("\u{f703}", 124, [.option, .shift], CalendarDate(year: 2025, monthIndex: 1, day: 28)),
            ("\u{f702}", 123, [.option, .shift], CalendarDate(year: 2024, monthIndex: 1, day: 28)),
        ]
        for step in steps {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: step.modifiers.union(.function), timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: step.characters,
                charactersIgnoringModifiers: step.characters, isARepeat: false, keyCode: step.keyCode))
            window.sendEvent(event)
            try await waitForLayout(window)
            XCTAssertEqual(state.events.selectedDate, step.expected, "Key \(step.keyCode), modifiers \(step.modifiers)")
            XCTAssertEqual(state.events.monthDate.year, step.expected.year)
            XCTAssertEqual(state.events.monthDate.monthIndex, step.expected.monthIndex)
            XCTAssertFalse(state.panel.isNewEventSheetPresented)
        }
        let selected = state.events.selectedDate
        let otherCommands: [(String, UInt16, NSEvent.ModifierFlags)] = [
            ("\u{f703}", 124, [.control, .option, .function]),
            ("\r", 36, [.option]),
        ]
        for (characters, code, modifiers) in otherCommands {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(event)
            try await waitForLayout(window)
            XCTAssertEqual(state.events.selectedDate, selected)
            XCTAssertFalse(state.panel.isNewEventSheetPresented)
        }
        let confirm = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        window.sendEvent(confirm)
        try await waitUntil("Return opens a draft for the selected grid day") { state.panel.isNewEventSheetPresented }
        XCTAssertEqual(state.panel.newEventInitialDate, CalendarDate(year: 2024, monthIndex: 1, day: 28))
    }

    func testEventDateFieldsKeepTheirWidthAcrossSingleAndDoubleDigitDates() throws {
        let metrics = SizeMetrics.metrics(for: .small)
        for locale in [Locale(identifier: "ru_RU"), Locale(identifier: "en_US")] {
            let calendar = Calendar.equinoxGregorian(locale: locale, timeZone: .gmt)
            let range = EventDraftDefaults.supportedDateRange(calendar: calendar)
            let title = String(localized: "Ends", bundle: .equinox, comment: "End date field")
            for showsTime in [true, false] {
                func width(month: Int, day: Int) throws -> CGFloat {
                    let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 9)))
                    let view = NSHostingView(rootView: EventDatePicker(
                        title: title, selection: .constant(date), range: range, showsTime: showsTime,
                        calendar: calendar, today: .today(calendar: calendar), weekStartWeekday: 1, metrics: metrics, onPresentationChange: { _ in }
                    ).environment(\.locale, locale).fixedSize())
                    return view.fittingSize.width
                }
                let short = try width(month: 5, day: 9)
                let long = try width(month: 12, day: 10)
                XCTAssertGreaterThan(short, 0)
                XCTAssertEqual(short, long, accuracy: 1, "The date button should stay aligned in \(locale.identifier)")
                XCTAssertLessThanOrEqual(long, metrics.sheetWidth - 2 * ModalDesign.contentPadding)
            }
        }
    }

    func testAllDayEndPickerShowsTheInclusiveRangeAndCanChooseOneDay() async throws {
        let context = try CalendarTestContext(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")))
        defer { context.cleanUp() }
        let state = context.appState
        let calendar = state.displayCalendar
        let first = CalendarDate(year: 2026, monthIndex: 11, day: 29)
        let last = first.addingDays(4)
        context.showWorkEvents([], on: first)
        await context.finishInitialization()
        var draft = NewEventFormState(dates: (first.date(in: calendar), last.addingDays(1).date(in: calendar)), calendar: calendar)
        draft.setAllDay(true, calendar: calendar)
        draft.title = "Winter trip"
        state.collapseNewEvent(draft)
        state.presentNewEvent(on: first)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: NewEventSheet(appState: state, metrics: metrics)
            .environment(\.autocorrectionDisabled, true))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: metrics.sheetWidth, height: 630),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        if let editor = window.fieldEditor(true, for: nil) { disableAutomaticTextServices(in: editor) }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let ends = String(localized: "Ends", bundle: .equinox)
        let chooser = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == ends
        })
        XCTAssertEqual(chooser.accessibilityPerformPress?(), true)
        let datesLabel = String(localized: "Event dates", bundle: .equinox)
        func summary(in window: NSWindow) -> AnyObject? {
            window.contentView.flatMap { view in
                accessibilityDescendants(of: view).first { $0.accessibilityLabel?() == datesLabel }
            }
        }
        try await waitUntil("The event end picker displays the trip dates") {
            NSApp.windows.contains { $0.isVisible && summary(in: $0) != nil }
        }
        let picker = try XCTUnwrap(NSApp.windows.first { $0.isVisible && summary(in: $0) != nil })
        try await waitForLayout(picker)
        let locale = calendar.locale ?? EquinoxFormatters.appLocale
        let dates = EquinoxFormatters.dateRange(from: first, through: last, locale: locale)
        let duration = try XCTUnwrap(EquinoxFormatters.eventDuration(from: first.date(in: calendar),
            to: last.addingDays(1).date(in: calendar), isAllDay: true, calendar: calendar, locale: locale))
        XCTAssertEqual(summary(in: picker)?.accessibilityValue?() as String?, dates)
        let days = accessibilityDescendants(of: try XCTUnwrap(picker.contentView))
        let durationLabel = String(localized: "Duration", bundle: .equinox)
        XCTAssertEqual(days.first { $0.accessibilityLabel?() == durationLabel }?.accessibilityValue?() as String?, duration)
        func button(_ day: CalendarDate) throws -> AnyObject {
            try XCTUnwrap(accessibilityDescendants(of: try XCTUnwrap(picker.contentView)).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == EquinoxFormatters.fullDate(day, locale: locale)
            })
        }
        func endHighlight(_ day: CalendarDate) throws -> CGFloat {
            let content = try XCTUnwrap(picker.contentView)
            let screen = try XCTUnwrap(try button(day).accessibilityFrame?())
            let cell = content.convert(picker.convertFromScreen(screen), from: nil)
            // Sample inside the focus ring, clear of the numeral and any weekend tint.
            let sample = NSRect(x: cell.midX, y: cell.minY + EquinoxDesign.spacingXS, width: 1, height: 1)
            let pixels = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: sample))
            content.cacheDisplay(in: sample, to: pixels)
            let color = try XCTUnwrap(pixels.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
            return color.blueComponent - color.redComponent
        }
        let committedHighlight = try endHighlight(last)
        XCTAssertEqual(try button(first.addingDays(-1)).isAccessibilityEnabled?(), false)
        let candidate = first.addingDays(2)
        let shorter = try XCTUnwrap(EquinoxFormatters.eventDuration(from: first.date(in: calendar),
            to: candidate.addingDays(1).date(in: calendar), isAllDay: true, calendar: calendar, locale: locale))
        let help = String(format: String(localized: "The event would last %@.", bundle: .equinox), shorter)
        XCTAssertEqual(try button(candidate).accessibilityHelp?(), help)
        let next = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function],
            timestamp: 0, windowNumber: picker.windowNumber, context: nil,
            characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124))
        picker.sendEvent(next)
        try await waitForLayout(picker)
        let preview = String(localized: "Proposed event dates", bundle: .equinox)
        let proposed = accessibilityDescendants(of: try XCTUnwrap(picker.contentView)).first { $0.accessibilityLabel?() == preview }
        XCTAssertEqual(proposed?.accessibilityValue?() as String?, EquinoxFormatters.dateRange(from: first, through: last.addingDays(1), locale: locale))
        XCTAssertEqual(try endHighlight(last.addingDays(1)), committedHighlight, accuracy: 0.05)
        XCTAssertGreaterThan(committedHighlight - (try endHighlight(last)), 0.2, "Only the proposed end keeps the solid fill")
        XCTAssertEqual(chooser.accessibilityValue?() as String?, EquinoxFormatters.fullDate(last, locale: locale))
        let start = try button(first)
        XCTAssertEqual(start.accessibilityValue?() as String?, String(localized: "Event start", bundle: .equinox))
        XCTAssertEqual(start.accessibilityPerformPress?(), true)
        try await waitUntil("The first day is also a valid end") {
            !picker.isVisible && chooser.accessibilityValue?() as String? == EquinoxFormatters.fullDate(first, locale: locale)
        }
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
        let addTitle = String(localized: "Add", bundle: .equinox)
        let add = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .button && ($0.accessibilityLabel?() == addTitle || $0.accessibilityTitle?() == addTitle)
        })
        XCTAssertEqual(add.accessibilityPerformPress?(), true)
        try await waitUntil("The all-day event is saved once") { context.store.createdDrafts.count == 1 }
        let saved = try XCTUnwrap(context.store.createdDrafts.first)
        XCTAssertTrue(saved.isAllDay)
        XCTAssertEqual(saved.startDate, first.date(in: calendar))
        XCTAssertEqual(saved.endDate, first.addingDays(1).date(in: calendar))
    }

    func testReturnInAnAllDayPickerOffersAValidReplacementForASkippedLocalDate() async throws {
        let restore = enableManualAccessibility()
        defer { restore() }
        let fields = Calendar.equinoxGregorian(timeZone: .gmt)
        let local = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        let skipped = CalendarDate(year: 2011, monthIndex: 11, day: 30)
        let next = skipped.addingDays(1)
        var selection = skipped.date(in: fields)
        var closed = 0
        let view = NSHostingView(rootView: EventDateCalendar(
            selection: Binding(get: { selection }, set: { selection = $0 }),
            range: EventDraftDefaults.supportedDateRange(calendar: fields), calendar: fields, localCalendar: local,
            today: .today(calendar: local), weekStartWeekday: 1, metrics: .metrics(for: .small), onClose: { closed += 1 }))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let label = EquinoxFormatters.fullDate(skipped, locale: fields.locale ?? .autoupdatingCurrent)
        let disabledDay = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
        })
        XCTAssertEqual(disabledDay.isAccessibilityEnabled?(), false)
        XCTAssertEqual(CalendarDate(date: selection, calendar: fields), skipped, "Opening the picker must preserve the draft")
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        window.sendEvent(enter)
        try await waitUntil("Return confirmed the proposed date") { closed == 1 }
        XCTAssertEqual(CalendarDate(date: selection, calendar: fields), next)
    }

    func testDateCalendarMonthPickerOffersOnlyReachableMonthsAndMarksDisplayedMonth() async throws {
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = EquinoxFormatters.appLocale
        func date(_ month: Int, day: Int = 12) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 10)))
        }
        let original = try date(9)
        var selection = original
        var closeCount = 0
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: EventDateCalendar(
            selection: Binding(get: { selection }, set: { selection = $0 }),
            range: try date(7)...date(11), calendar: calendar, today: .today(calendar: calendar), weekStartWeekday: 1,
            metrics: metrics, onClose: { closeCount += 1 }))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        let observer = OpenedMenuCapture()
        NotificationCenter.default.addObserver(observer, selector: #selector(OpenedMenuCapture.didOpen(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(observer) }
        func openMonthMenu() async throws -> NSMenu {
            observer.menu = nil
            let inset = EquinoxDesign.spacingMD + metrics.toolbarButtonSize / 2
            let point = NSPoint(x: inset, y: view.isFlipped ? inset : view.bounds.height - inset)
            try click(at: view.convert(point, to: nil), in: window)
            try await waitUntil("Month menu opens") { observer.menu != nil }
            return try XCTUnwrap(observer.menu)
        }
        let names = calendar.standaloneMonthSymbols.map { $0.capitalized(with: calendar.locale) }
        for index in [8, 9] {
            let menu = try await openMonthMenu()
            XCTAssertEqual(menu.items.filter(\.isEnabled).map(\.title), Array(names[6...10]))
            XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), [names[index]])
            if index == 8 {
                let next = try XCTUnwrap(menu.items.firstIndex { $0.title == names[9] })
                menu.performActionForItem(at: next)
                try await waitForLayout(window)
            }
        }
        XCTAssertEqual(selection, original, "Browsing a month must not commit an event date")
        XCTAssertEqual(closeCount, 0)
        func sendKey(_ characters: String, code: UInt16) async throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(event)
            try await waitForLayout(window)
        }
        try await sendKey("\u{f703}", code: 124)
        XCTAssertEqual(selection, original, "Moving within October leaves the event on its original date")
        let choose = String(localized: "Choose", bundle: .equinox)
        let candidate = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .button && ($0.accessibilityLabel?() == choose || $0.accessibilityTitle?() == choose)
        })
        let october = CalendarDate(date: try date(10, day: 13), calendar: calendar)
        XCTAssertEqual(candidate.accessibilityValue?() as String?, EquinoxFormatters.fullDate(october, locale: EquinoxFormatters.appLocale))
        XCTAssertEqual(closeCount, 0)

        let menu = try await openMonthMenu()
        let november = try XCTUnwrap(menu.items.firstIndex { $0.title == names[10] })
        menu.performActionForItem(at: november)
        try await waitForLayout(window)
        try await sendKey("\r", code: 36)
        XCTAssertEqual(selection, try date(11), "Return picks the reachable date in the displayed month")
        XCTAssertEqual(closeCount, 1)
    }

    func testDateCalendarKeyboardSelectionHonorsBothBoundsAndPreservesTime() async throws {
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ day: Int, hour: Int = 9, minute: Int = 30) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute)))
        }
        let original = try date(11)
        var selection = original
        var closes = 0
        let range = try date(10, hour: 0, minute: 0)...date(12, hour: 23, minute: 59)
        let metrics = SizeMetrics.metrics(for: .medium)
        let content = EventDateCalendar(selection: Binding(get: { selection }, set: { selection = $0 }),
                                        range: range, calendar: calendar, today: .today(calendar: calendar), weekStartWeekday: 1,
                                        metrics: metrics, onClose: { closes += 1 })
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 400),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: content)
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let steps: [(characters: String, keyCode: UInt16, expectedDay: Int)] = [
            ("\u{f702}", 123, 10), ("\u{f702}", 123, 10),
            ("\u{f703}", 124, 11), ("\u{f703}", 124, 12), ("\u{f703}", 124, 12),
            ("\u{f700}", 126, 12), ("\u{f701}", 125, 12),
        ]
        let dayToChoose = String(localized: "Date to choose", bundle: .equinox)
        for step in steps {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: step.characters, charactersIgnoringModifiers: step.characters,
                isARepeat: false, keyCode: step.keyCode))
            window.sendEvent(event)
            try await waitForLayout(window)
            XCTAssertEqual(selection, original, "Arrow keys only preview a date")
            let expected = CalendarDate(date: try date(step.expectedDay), calendar: calendar)
            let candidates = accessibilityDescendants(of: try XCTUnwrap(window.contentView)).filter {
                $0.accessibilityRole?() == .button && ($0.accessibilityValue?() as String?)?.contains(dayToChoose) == true
            }
            let name = EquinoxFormatters.fullDate(expected, locale: calendar.locale ?? .autoupdatingCurrent)
            XCTAssertEqual(candidates.compactMap { $0.accessibilityLabel?() }, step.expectedDay == 11 ? [] : [name])
            XCTAssertEqual(closes, 0)
        }

        for (characters, code, modifiers): (String, UInt16, NSEvent.ModifierFlags) in [
            ("\u{f702}", 123, [.control, .option, .function]), ("\r", 36, [.option])
        ] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(event)
            try await waitForLayout(window)
            XCTAssertEqual(selection, original)
            XCTAssertEqual(closes, 0)
        }
        let confirm = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        window.sendEvent(confirm)
        try await waitForLayout(window)
        XCTAssertEqual(selection, try date(12), "Return applies the preview and preserves the time")
        XCTAssertEqual(closes, 1)

        let supported = EventDraftDefaults.supportedDateRange(calendar: calendar)
        let exclusiveMidnight = supported.upperBound.addingTimeInterval(1)
        selection = exclusiveMidnight
        window.contentView = NSHostingView(rootView: EventDateCalendar(
            selection: Binding(get: { selection }, set: { selection = $0 }),
            range: supported.lowerBound...exclusiveMidnight, calendar: calendar, today: .today(calendar: calendar), weekStartWeekday: 1,
            metrics: metrics, onClose: { closes += 1 }))
        try await waitForLayout(window)
        window.sendEvent(confirm)
        try await waitForLayout(window)
        XCTAssertEqual(selection, exclusiveMidnight, "Opening and confirming the end field preserves the final day's exclusive end")
        XCTAssertEqual(closes, 2)

        selection = exclusiveMidnight.addingTimeInterval(-3600)
        window.contentView = NSHostingView(rootView: EventDateCalendar(
            selection: Binding(get: { selection }, set: { selection = $0 }),
            range: supported.lowerBound...exclusiveMidnight, calendar: calendar, today: .today(calendar: calendar), weekStartWeekday: 1,
            metrics: metrics, onClose: { closes += 1 }))
        try await waitForLayout(window)
        let right = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124))
        window.sendEvent(right)
        try await waitForLayout(window)
        window.sendEvent(confirm)
        try await waitForLayout(window)
        XCTAssertEqual(selection, exclusiveMidnight, "An event on December 31 can choose the following midnight as its end")
        XCTAssertEqual(closes, 3)
    }

    func testDateCalendarEscapeDoesNotReachDrawerCancel() async throws {
        let existingWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
        let probe = DateCalendarEscapeProbe()
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: DateCalendarEscapeHarness(probe: probe))
        defer { window.orderOut(nil); window.contentView = nil }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try await waitUntil("Date popover visible") {
            NSApp.windows.contains { $0 !== window && $0.isVisible && !existingWindows.contains(ObjectIdentifier($0)) }
        }
        let popover = try XCTUnwrap(NSApp.windows.first {
            $0 !== window && $0.isVisible && !existingWindows.contains(ObjectIdentifier($0))
        })
        let original = probe.date
        let next = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function],
            timestamp: 0, windowNumber: popover.windowNumber, context: nil,
            characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124))
        try await waitForLayout(popover)
        NSApp.sendEvent(next)
        try await waitForLayout(popover)
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: popover.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53
        ))
        NSApp.sendEvent(escape)
        try await waitUntil("Calendar consumes Escape") { probe.calendarCloseCount == 1 && !popover.isVisible }
        XCTAssertEqual(probe.calendarCloseCount, 1)
        XCTAssertEqual(probe.date, original, "Escape discards the preview")
        XCTAssertEqual(probe.drawerCloseCount, 0, "Escape must be consumed by the focused date calendar")
        XCTAssertFalse(popover.isVisible)
        XCTAssertTrue(window.isVisible)
        let drawerEscape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53
        ))
        NSApp.sendEvent(drawerEscape)
        try await waitUntil("Drawer consumes second Escape") { probe.drawerCloseCount == 1 }
        XCTAssertEqual(probe.drawerCloseCount, 1, "The next Escape must reach the drawer")
    }

    func testPinnedPanelFollowsLateStatusItemMovesUntilManuallyMoved() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.isPinned = true
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let button = try XCTUnwrap(statusItem.button)
        let statusWindow = try XCTUnwrap(button.window)
        let originalStatusFrame = statusWindow.frame
        defer { statusWindow.setFrame(originalStatusFrame, display: false) }
        let statusScreen = try XCTUnwrap(statusWindow.screen)
        let screen = statusScreen.visibleFrame
        let statusY = statusScreen.frame.maxY - NSStatusBar.system.thickness
        let controller = PanelWindowController(appState: state)
        defer { controller.hide() }

        for size in SizePreference.allCases {
            state.preferences.sizePreference = size.rawValue
            controller.show(statusItem: statusItem, isPinned: true)
            let window = try XCTUnwrap(controller.window)
            try await waitForLayout(window)
            XCTAssertEqual(window.level, .floating)
            XCTAssertTrue(window.isMovableByWindowBackground)

            // Reproduce menu bar layout continuing after the restored panel opens.
            for anchorX in [screen.midX - 80, screen.midX + 80] {
                statusWindow.setFrameOrigin(NSPoint(x: anchorX - button.frame.midX, y: statusY))
                controller.repositionUnderStatusItem(statusItem)
                let anchor = statusWindow.convertToScreen(button.frame)
                XCTAssertEqual(window.frame.midX, anchor.midX, accuracy: 1, "Pinned \(size) panel must follow the icon at login")
                XCTAssertLessThanOrEqual(window.frame.maxY, anchor.minY)
            }

            // AppKit posts willMove when a user starts dragging the floating panel.
            NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: window)
            let destinationScreen = NSScreen.screens.first { $0 != statusScreen } ?? statusScreen
            let destination = destinationScreen.visibleFrame
            window.setFrameOrigin(NSPoint(x: destination.midX - window.frame.width / 2,
                                          y: destination.maxY - window.frame.height - 40))
            let manuallyPositioned = window.frame
            statusWindow.setFrameOrigin(NSPoint(x: screen.midX - 120 - button.frame.midX, y: statusY))
            controller.repositionUnderStatusItem(statusItem)
            XCTAssertEqual(window.frame.origin.x, manuallyPositioned.minX, accuracy: 1)
            // Adapting the agenda to the destination screen resizes the panel from its top edge.
            XCTAssertEqual(window.frame.maxY, manuallyPositioned.maxY, accuracy: 1)
            XCTAssertEqual(window.screen, destinationScreen)
            XCTAssertEqual(state.layout.panelAgendaMaxHeight, PanelAgendaLayout.maxHeight(
                metrics: .metrics(for: size), calendarRowCount: state.preferences.calendarRowCount,
                screenVisibleHeight: destination.height))

            state.isPinned = false
            controller.applyPinState(isPinned: false, statusItem: statusItem)
            XCTAssertEqual(window.level, .mainMenu)
            XCTAssertFalse(window.isMovableByWindowBackground)
            XCTAssertEqual(window.frame.midX, statusWindow.convertToScreen(button.frame).midX, accuracy: 1)
            state.isPinned = true
            controller.applyPinState(isPinned: true, statusItem: statusItem)
            controller.hide()
        }
    }

    private func statusItemPanel(for state: AppState, file: StaticString = #filePath, line: UInt = #line) throws -> KeyablePanel {
        // A previous test's window can be released during initialization and its address reused.
        // Identify the panel by its hosted state, independently of desktop focus.
        let panels = NSApp.windows.compactMap { $0 as? KeyablePanel }.filter { panel in
            let host = panel.contentViewController as? NSHostingController<MainPanelView>
            return host?.rootView.appState === state
        }
        XCTAssertEqual(panels.count, 1, file: file, line: line)
        return try XCTUnwrap(panels.first, file: file, line: line)
    }

    func testStatusItemAppliesAppearanceAndSizeNotifications() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let event = context.event(start: context.now)
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [day: [event]]) }
        await context.finishInitialization()
        state.events.refreshTodayAndMeetingIndicator()
        XCTAssertTrue(state.events.shouldShowMeetingIndicator)
        state.isPinned = true
        state.preferences.isPinnedPanelVisible = false
        let controller = StatusItemController(appState: state)
        controller.setup()
        defer { controller.teardown() }
        state.onRequestPresentPanel?()
        let window = try statusItemPanel(for: state)
        defer { window.orderOut(nil) }
        try await waitForLayout(window)

        func statusButton(in view: NSView) -> NSStatusBarButton? {
            if let button = view as? NSStatusBarButton, (button.target as? StatusItemController) === controller {
                return button
            }
            return view.subviews.lazy.compactMap { statusButton(in: $0) }.first
        }
        let button = try XCTUnwrap(NSApp.windows.compactMap(\.contentView)
            .lazy.compactMap { statusButton(in: $0) }.first)
        XCTAssertFalse(button.isHighlighted)
        button.performClick(nil)
        XCTAssertFalse(window.isVisible)
        state.setPinned(false)
        // Sending the action directly skips AppKit's release of the pressed highlight.
        button.performClick(nil)
        try await waitUntil("An open popover keeps its menu bar button highlighted after the click") {
            window.isVisible && button.isHighlighted && button.state == .on
        }
        state.setPinned(true)
        XCTAssertFalse(button.isHighlighted, "Pinning makes the panel independent of the menu bar")
        XCTAssertEqual(button.state, .off)
        let meetingValue = String(localized: "Online meeting now or soon", bundle: .equinox,
                                  comment: "Meaning of the camera in the menu bar")
        let scale = button.window?.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        enum ExpectedIcon { case date, calendar, meeting, none }
        let cases: [(Bool, String?, Bool, ExpectedIcon, NSControl.ImagePosition)] = [
            (false, "HH:mm", true, .date, .imageLeading),
            (false, nil, false, .date, .imageOnly),
            (true, "HH:mm", false, .none, .noImage),
            (true, nil, false, .calendar, .imageOnly),
            (true, nil, true, .meeting, .imageOnly),
            (true, "HH:mm", true, .meeting, .imageLeading),
        ]
        for (hidden, clock, showsMeeting, kind, position) in cases {
            state.preferences.isIconHidden = hidden
            state.preferences.clockFormat = clock
            state.preferences.showMeetingIndicator = showsMeeting
            let expected: NSImage?
            switch kind {
            case .date:
                expected = try XCTUnwrap(MenuBarIconRenderer.iconImage(
                    text: MenuBarIconRenderer.iconText(prefs: state.preferences, calendar: state.calendar, today: day),
                    prefs: state.preferences, shouldShowMeetingIndicator: true, scale: scale))
            case .calendar:
                expected = try XCTUnwrap(MenuBarIconRenderer.hiddenDateFallbackImage(scale: scale))
            case .meeting:
                expected = try XCTUnwrap(MenuBarIconRenderer.meetingIndicatorImage(scale: scale))
            case .none:
                expected = nil
            }
            NotificationCenter.default.post(name: kEquinoxMenuBarAppearanceChanged, object: nil)
            try await waitUntil("Status item applies appearance notification: hidden=\(hidden), clock=\(clock ?? "none"), meeting=\(showsMeeting)") {
                button.title.isEmpty == (clock == nil)
                    && button.image?.tiffRepresentation == expected?.tiffRepresentation
            }
            // AppKit normalizes image-only placement when the title is empty.
            // With a clock title, the icon must precede it or be absent.
            if clock != nil { XCTAssertEqual(button.imagePosition, position) }
            if expected != nil { XCTAssertEqual(button.image?.isTemplate, true) }
            let value = try XCTUnwrap(button.accessibilityValue() as? String)
            XCTAssertTrue(value.hasPrefix(EquinoxFormatters.fullDate(day)))
            XCTAssertEqual(value.contains(meetingValue), showsMeeting)
            if clock != nil {
                XCTAssertTrue(value.contains(button.title.trimmingCharacters(in: .whitespaces)))
            } else if !showsMeeting {
                XCTAssertEqual(value, EquinoxFormatters.fullDate(day))
            }
        }

        let screen = try XCTUnwrap(button.window?.screen ?? NSScreen.main)
        for size in [SizePreference.small, .large, .medium] {
            state.preferences.sizePreference = size.rawValue
            let metrics = SizeMetrics.metrics(for: size)
            let expectedAgendaLimit = PanelAgendaLayout.maxHeight(
                metrics: metrics, calendarRowCount: state.preferences.calendarRowCount,
                screenVisibleHeight: screen.visibleFrame.height)
            NotificationCenter.default.post(name: kEquinoxSizePreferenceChanged, object: nil)
            try await waitUntil("Status item applies size notification: \(size)") {
                abs(window.frame.width - metrics.panelWidth) <= 1
                    && state.layout.panelAgendaMaxHeight == expectedAgendaLimit
            }
        }
    }

    func testStatusItemReopensTodayWithoutOverridingDeepLinksOrDrafts() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let controller = StatusItemController(appState: state)
        controller.setup()
        defer { controller.teardown() }
        let click = NSSelectorFromString("statusItemClicked")
        let today = state.events.todayDate
        let destination = "2028-02-29"
        let anotherDay = try XCTUnwrap(CalendarDateParsing.parseDayString(destination))

        // These assertions concern synchronous presentation/navigation state.
        // Keep the sequence in one actor turn: waiting for unrelated layout lets
        // real desktop focus or mouse events dismiss this test's popover.
        for isPinned in [false, true] {
            state.isPinned = isPinned
            state.selectDate(anotherDay)
            let previousScrollToken = state.events.agendaScrollToken
            XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
            let window = try statusItemPanel(for: state)
            defer { window.orderOut(nil) }
            XCTAssertTrue(window.isVisible)
            XCTAssertEqual(state.events.selectedDate, today)
            XCTAssertEqual(state.events.monthDate, today)
            XCTAssertTrue(state.events.agendaFocusesDayStart)
            XCTAssertGreaterThan(state.events.agendaScrollToken, previousScrollToken)

            state.selectDate(anotherDay)
            XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
            XCTAssertFalse(window.isVisible)
            XCTAssertEqual(state.events.selectedDate, anotherDay, "Closing must not reset navigation")
            XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
            XCTAssertEqual(state.events.selectedDate, today)
            XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))

            XCTAssertTrue(state.navigateToDeepLinkDateString(destination))
            XCTAssertTrue(window.isVisible)
            XCTAssertEqual(state.events.selectedDate, anotherDay, "Explicit date links must retain their destination")

            state.panel.newEventInitialDate = anotherDay
            state.panel.isNewEventSheetPresented = true
            XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
            XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
            XCTAssertEqual(state.panel.newEventInitialDate, anotherDay)
            XCTAssertTrue(state.panel.isNewEventSheetPresented)
            XCTAssertEqual(state.events.selectedDate, anotherDay, "Returning to an unfinished draft must keep its context")
            XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
            state.dismissEventDrawer()
        }
    }

    func testDateLinkReturnsKeyboardFocusFromSettingsToThePinnedCalendar() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let originalPolicy = NSApp.activationPolicy()
        defer { NSApp.setActivationPolicy(originalPolicy) }
        state.isPinned = true
        let controller = StatusItemController(appState: state)
        controller.setup()
        defer { controller.teardown() }
        XCTAssertTrue(state.navigateToDeepLinkDateString("2028-02-29"))
        let panel = try statusItemPanel(for: state)
        defer { panel.orderOut(nil) }

        SettingsActivationHandler.openSettings(appState: state)
        let settings = try XCTUnwrap(NSApp.windows.first { $0.identifier?.rawValue == "equinoxSettingsWindow" })
        defer {
            settings.identifier = nil
            settings.contentViewController = nil
            settings.close()
        }
        try await waitUntil("Settings has keyboard focus while the calendar remains pinned") { settings.isKeyWindow && panel.isVisible }
        XCTAssertTrue(state.navigateToDeepLinkDateString("2030-10-19"))
        XCTAssertEqual(state.events.selectedDate, CalendarDate(year: 2030, monthIndex: 9, day: 19))
        try await waitUntil("The linked calendar receives keyboard focus") { panel.isKeyWindow }
    }

    func testStatusItemToggleHidesOpenDrawersInBothPanelModes() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let event = context.event(start: day.date(in: state.calendar))
        context.showWorkEvents([event], on: day)
        await context.finishInitialization()
        let controller = StatusItemController(appState: state)
        controller.setup()
        defer { controller.teardown() }
        let click = NSSelectorFromString("statusItemClicked")

        for isPinned in [false, true] {
            state.isPinned = isPinned
            for isCreating in [true, false] {
                state.panel.isNewEventSheetPresented = isCreating
                state.panel.newEventInitialDate = isCreating ? day : nil
                state.panel.isEventDetailPresented = !isCreating
                state.panel.selectedEvent = isCreating ? nil : event
                state.onRequestPresentPanel?()
                let window = try statusItemPanel(for: state)
                XCTAssertTrue(window.isVisible)
                defer { window.orderOut(nil) }

                for pinned in [!isPinned, isPinned] {
                    state.setPinned(pinned)
                    XCTAssertEqual(window.level, pinned ? .floating : .mainMenu)
                    XCTAssertEqual(window.isMovableByWindowBackground, pinned)
                    XCTAssertTrue(window.isVisible, "Changing pinning must preserve the open drawer")
                }

                XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
                XCTAssertFalse(window.isVisible, "The status item must hide an open drawer, including when pinned")
                XCTAssertFalse(state.panel.isPanelVisible)
                XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
                XCTAssertTrue(window.isVisible)
                XCTAssertTrue(state.panel.isPanelVisible)
                XCTAssertEqual(state.panel.isNewEventSheetPresented, isCreating)
                XCTAssertEqual(state.panel.selectedEvent?.id, isCreating ? nil : event.id)

                XCTAssertTrue(NSApp.sendAction(click, to: controller, from: nil))
                state.dismissEventDrawer()
            }
        }
    }

    func testEventDrawersAllowOutsideDismissalAndSurviveReopening() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let event = context.event(start: day.date(in: state.calendar))
        context.showWorkEvents([event], on: day)
        await context.finishInitialization()
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let controller = PanelWindowController(appState: state)
        defer { controller.hide() }
        controller.onDismissRequested = { [weak controller] in controller?.hide() }
        let monitor = PanelDismissMonitor()
        defer { monitor.teardown() }

        for isCreating in [true, false] {
            state.panel.isNewEventSheetPresented = isCreating
            state.panel.newEventInitialDate = isCreating ? day : nil
            state.panel.isEventDetailPresented = !isCreating
            state.panel.selectedEvent = isCreating ? nil : event
            controller.show(statusItem: statusItem, isPinned: false)
            try await waitUntil("Panel visible") { controller.isVisible && controller.window?.contentView != nil }
            let window = try XCTUnwrap(controller.window)
            let content = try XCTUnwrap(window.contentView)
            XCTAssertFalse(controller.hasAttachedSheet, "An inline event drawer must not block hiding the panel")
            monitor.updateMonitoring(
                isPinned: false,
                isPanelVisible: true,
                isModalSheetPresented: { controller.hasAttachedSheet },
                isEquinoxWindow: { controller.isEquinoxCalendarWindow($0, statusItem: statusItem) },
                statusItemFrame: { nil },
                onOutsideClick: { controller.hide() }
            )

            monitor.handleMouseDown(window: window, screenLocation: .zero)
            XCTAssertTrue(controller.isVisible, "Interacting with the drawer must keep the panel open")
            monitor.handleMouseDown(window: nil, screenLocation: .zero)
            XCTAssertFalse(controller.isVisible)
            XCTAssertFalse(state.panel.isPanelVisible)
            monitor.teardown()

            controller.show(statusItem: statusItem, isPinned: false)
            try await waitUntil("Panel reopened") { controller.isVisible }
            XCTAssertTrue(controller.isVisible)
            XCTAssertTrue(window.contentView === content, "Reopening must retain the hosted form and its draft")
            XCTAssertEqual(state.panel.isNewEventSheetPresented, isCreating)
            XCTAssertEqual(state.panel.newEventInitialDate, isCreating ? day : nil)
            XCTAssertEqual(state.panel.isEventDetailPresented, !isCreating)
            XCTAssertEqual(state.panel.selectedEvent?.id, isCreating ? nil : event.id)
            window.cancelOperation(nil)
            XCTAssertTrue(controller.isVisible, "The window must leave Escape handling to the inline drawer")
            controller.hide()
            state.dismissEventDrawer()
        }
        controller.show(statusItem: statusItem, isPinned: false)
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(controller.isVisible)
        window.cancelOperation(nil)
        XCTAssertFalse(controller.isVisible, "Escape dismisses the calendar when no drawer or sheet is open")
    }

    func testAttachedConfirmationSheetStillPreventsOutsideDismissal() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let controller = PanelWindowController(appState: context.appState)
        defer { controller.hide() }
        controller.onDismissRequested = { [weak controller] in controller?.hide() }
        controller.show(statusItem: statusItem, isPinned: false)
        let window = try XCTUnwrap(controller.window)
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: false)
        window.beginSheet(sheet, completionHandler: nil)
        defer {
            if window.attachedSheet === sheet { window.endSheet(sheet) }
            sheet.orderOut(nil)
        }
        XCTAssertTrue(controller.hasAttachedSheet)
        let monitor = PanelDismissMonitor()
        defer { monitor.teardown() }
        monitor.updateMonitoring(
            isPinned: false,
            isPanelVisible: true,
            isModalSheetPresented: { controller.hasAttachedSheet },
            isEquinoxWindow: { controller.isEquinoxCalendarWindow($0, statusItem: statusItem) },
            statusItemFrame: { nil },
            onOutsideClick: { controller.hide() }
        )

        monitor.handleMouseDown(window: nil, screenLocation: .zero)

        XCTAssertTrue(controller.isVisible)
        XCTAssertTrue(context.appState.panel.isPanelVisible)
        window.cancelOperation(nil)
        XCTAssertTrue(controller.isVisible, "A native confirmation sheet must block calendar-window dismissal")
    }

    func testDrawerHeaderCloseKeepsCalendarOpenInBothPanelModes() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let event = context.event(start: day.date(in: state.calendar))
        context.showWorkEvents([event], on: day)
        await context.finishInitialization()
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let controller = PanelWindowController(appState: state)
        defer { controller.hide() }
        controller.onDismissRequested = { [weak controller] in controller?.hide() }

        for isPinned in [false, true] {
            state.isPinned = isPinned
            for size in SizePreference.allCases {
                state.preferences.sizePreference = size.rawValue
                let metrics = SizeMetrics.metrics(for: size)
                for isCreating in [false, true] {
                    state.panel.isNewEventSheetPresented = isCreating
                    state.panel.newEventInitialDate = isCreating ? day : nil
                    state.panel.isEventDetailPresented = !isCreating
                    state.panel.selectedEvent = isCreating ? nil : event
                    controller.show(statusItem: statusItem, isPinned: isPinned)
                    try await waitUntil("Drawer laid out") {
                        controller.window?.contentView?.layoutSubtreeIfNeeded()
                        return abs((controller.window?.frame.width ?? 0) - metrics.panelWidth - metrics.sheetWidth) <= 1
                    }
                    let window = try XCTUnwrap(controller.window)
                    try await waitForLayout(window)
                    let expanded = window.frame
                    // A refresh can dismiss a detail whose calendar disappeared, exposing the toolbar at the click point.
                    guard state.panel.isModalSheetPresented,
                          abs(expanded.width - metrics.panelWidth - metrics.sheetWidth) <= 1 else {
                        return XCTFail("Drawer closed before the click: pinned=\(isPinned), size=\(size), creating=\(isCreating)")
                    }
                    let selectedDate = state.events.selectedDate
                    let monthDate = state.events.monthDate
                    let point = NSPoint(
                        x: metrics.sheetWidth - EquinoxDesign.panelPadding - metrics.toolbarButtonSize / 2,
                        y: window.contentLayoutRect.height - EquinoxDesign.panelPadding - metrics.toolbarButtonSize / 2
                    )
                    try click(at: point, in: window)
                    try await waitUntil("Header closes drawer") {
                        !state.panel.isModalSheetPresented && abs(window.frame.width - metrics.panelWidth) <= 1
                    }

                    XCTAssertFalse(state.panel.isModalSheetPresented, "The header close button must dismiss only the drawer")
                    XCTAssertNil(state.panel.collapsedNewEvent)
                    XCTAssertNil(state.panel.selectedEvent)
                    XCTAssertNil(state.panel.newEventInitialDate)
                    XCTAssertTrue(controller.isVisible)
                    XCTAssertTrue(state.panel.isPanelVisible)
                    XCTAssertEqual(state.events.selectedDate, selectedDate)
                    XCTAssertEqual(state.events.monthDate, monthDate)
                    XCTAssertEqual(window.frame.width, metrics.panelWidth, accuracy: 1)
                    if isPinned {
                        XCTAssertEqual(window.frame.maxX, expanded.maxX, accuracy: 1)
                    }
                    controller.hide()
                }
            }
        }
    }

    func testEventDrawerPreservesCalendarHeightAndWindowRightEdge() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.isPinned = true
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        let controller = PanelWindowController(appState: state)
        defer { controller.hide() }
        controller.show(statusItem: statusItem, isPinned: true)
        let statusScreen = try XCTUnwrap(statusItem.button?.window?.screen ?? NSScreen.main)
        for size in SizePreference.allCases {
            state.preferences.sizePreference = size.rawValue
            let metrics = SizeMetrics.metrics(for: size)
            controller.handleSizePreferenceChanged(statusItem: statusItem)
            XCTAssertEqual(state.layout.panelAgendaMaxHeight,
                           PanelAgendaLayout.maxHeight(metrics: metrics,
                                                       calendarRowCount: state.preferences.calendarRowCount,
                                                       screenVisibleHeight: statusScreen.visibleFrame.height),
                           "Changing size must update the agenda limit before resizing the already-open window")
            try await waitUntil("Calendar window resized") {
                controller.window?.contentView?.layoutSubtreeIfNeeded()
                return abs((controller.window?.frame.width ?? 0) - metrics.panelWidth) <= 1
            }
            let window = try XCTUnwrap(controller.window)
            try await waitForLayout(window)
            let heightWithAgenda = window.frame.height
            let allocatedAgendaHeight = AgendaLayout.agendaHeight(
                maxHeight: state.layout.panelAgendaMaxHeight,
                heightRatio: state.preferences.agendaHeightRatio
            ) + EquinoxDesign.sectionSpacing
            state.preferences.showsAgenda = false
            try await waitUntil("Hiding agenda reduces the panel height") {
                window.frame.height < heightWithAgenda - 1
            }
            try await waitForLayout(window)
            XCTAssertEqual(heightWithAgenda - window.frame.height, allocatedAgendaHeight,
                           accuracy: 1, "Hiding the agenda releases its height and the gap below the grid: \(size)")
            state.preferences.showsAgenda = true
            try await waitUntil("Showing agenda restores the panel height") {
                abs(window.frame.height - heightWithAgenda) <= 1
            }
            try await waitForLayout(window)
            let screen = try XCTUnwrap(window.screen).visibleFrame
            window.setFrameOrigin(NSPoint(x: screen.maxX - metrics.panelWidth - EquinoxDesign.panelScreenMargin,
                                          y: screen.maxY - window.frame.height - EquinoxDesign.panelScreenMargin))
            let collapsed = window.frame
            let content = try XCTUnwrap(window.contentView)
            let geometry = WindowGeometryProbe()
            content.postsFrameChangedNotifications = true
            let observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: content, queue: .main) { _ in
                MainActor.assumeIsolated {
                    geometry.maximumWidthMismatch = max(geometry.maximumWidthMismatch,
                        abs(content.frame.width - window.contentLayoutRect.width))
                }
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            state.panel.isNewEventSheetPresented = true
            try await waitUntil("Drawer expanded") { abs(window.frame.width - metrics.panelWidth - metrics.sheetWidth) <= 1 }
            try await waitForLayout(window)
            let expanded = window.frame
            XCTAssertEqual(expanded.width, metrics.panelWidth + metrics.sheetWidth, accuracy: 1)
            XCTAssertEqual(expanded.height, collapsed.height, accuracy: 1, "The form must scroll within the calendar height")
            XCTAssertEqual(expanded.maxX, collapsed.maxX, accuracy: 1, "The drawer expands to the left")
            XCTAssertEqual(expanded.maxY, collapsed.maxY, accuracy: 1)
            XCTAssertNil(window.attachedSheet, "Creating an event must not cover the calendar with a sheet")
            state.dismissEventDrawer()
            try await waitUntil("Drawer collapsed") { abs(window.frame.width - metrics.panelWidth) <= 1 }
            try await waitForLayout(window)
            XCTAssertEqual(window.frame.width, metrics.panelWidth, accuracy: 1)
            XCTAssertEqual(window.frame.maxX, collapsed.maxX, accuracy: 1)
            XCTAssertLessThanOrEqual(geometry.maximumWidthMismatch, 1, "Content must resize with the window, without an intermediate jump")
        }
    }

    func testClearingARecordedShortcutRemovesItsExactSearchResult() async throws {
        let original = KeyboardShortcuts.getShortcut(for: .togglePanel)
        let enabled = KeyboardShortcuts.isEnabled
        KeyboardShortcuts.isEnabled = false
        KeyboardShortcuts.setShortcut(nil, for: .togglePanel)
        defer {
            KeyboardShortcuts.setShortcut(original, for: .togglePanel)
            KeyboardShortcuts.isEnabled = enabled
        }

        let size = NSSize(width: SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth, height: SettingsDesign.windowMinHeight)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: ShortcutsSettingsTab())
        window.contentView = view
        defer { window.contentView = nil }
        func buttons(in parent: NSView) -> [NSButton] {
            parent.subviews.flatMap { child in
                (child as? NSButton).map { [$0] } ?? buttons(in: child)
            }
        }

        try await waitForLayout(window)
        let capture = try XCTUnwrap(buttons(in: view).compactMap { $0 as? ShortcutCaptureButton }.first)
        func recordF12() throws {
            XCTAssertTrue(window.makeFirstResponder(capture))
            capture.handleKeyEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .function, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(kVK_F12)
            )))
        }
        try recordF12()
        let shortcut = KeyboardShortcuts.Shortcut(.f12)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .togglePanel), shortcut)
        try await waitForLayout(window)
        let clearTitle = String(localized: "Clear shortcut", bundle: .equinox)
        let reset = try XCTUnwrap(buttons(in: view).first { $0.toolTip == clearTitle && !$0.isHidden })
        XCTAssertTrue(window.makeFirstResponder(capture))
        XCTAssertTrue(capture.isRecording)
        _ = reset.accessibilityPerformPress()
        try await waitForLayout(window)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: .togglePanel))
        XCTAssertFalse(capture.isRecording, "Clearing by accessibility must release keyboard capture while the recorder is still visible")
        XCTAssertEqual(capture.title, String(localized: "Record Shortcut", bundle: .equinox))
        XCTAssertFalse(KeyboardShortcuts.isEnabled, "Clearing restores the previous global-shortcut setting")
        try recordF12()
        view.rootView = ShortcutsSettingsTab(searchText: shortcut.description)
        try await waitForLayout(window)
        let clear = try XCTUnwrap(buttons(in: view).first { $0.toolTip == clearTitle && !$0.isHidden })
        clear.performClick(nil)
        try await waitForLayout(window)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: .togglePanel))
        XCTAssertFalse(buttons(in: view).contains { $0 is ShortcutCaptureButton })
    }

    func testAppearanceNavigationKeepsThePaneAcrossSearchAndSidebarChanges() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.panel.settingsTab = .appearance
        let restore = enableManualAccessibility()
        defer { restore() }
        let controller = NSHostingController(rootView: SettingsView(appState: state))
        let size = NSSize(width: SettingsDesign.windowMinWidth, height: SettingsDesign.windowMinHeight)
        controller.view.setFrameSize(size)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(size)
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        func segment(_ pane: AppearancePane) -> AnyObject? {
            accessibilityDescendants(of: controller.view).first {
                $0.accessibilityRole?() == .radioButton && $0.accessibilityLabel?() == pane.title
            }
        }
        func hasControl(_ label: String) -> Bool {
            accessibilityDescendants(of: controller.view).contains { $0.accessibilityLabel?() == label }
        }
        func panePicker(in view: NSView) -> NSSegmentedControl? {
            if let picker = view as? NSSegmentedControl, picker.segmentCount == AppearancePane.allCases.count {
                return picker
            }
            return view.subviews.lazy.compactMap(panePicker(in:)).first
        }
        XCTAssertTrue(hasControl(String(localized: "Appearance section", bundle: .equinox)))
        for pane in AppearancePane.allCases {
            let frame = try XCTUnwrap(segment(pane)?.accessibilityFrame?(), pane.title)
            XCTAssertTrue(window.frame.contains(frame), "The full segment must fit at the minimum window width")
        }
        let picker = try XCTUnwrap(panePicker(in: controller.view))
        XCTAssertTrue(window.makeFirstResponder(picker))
        let frame = try XCTUnwrap(segment(.agenda)?.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        let showAgenda = String(localized: "Show agenda", bundle: .equinox)
        try await waitUntil("Agenda controls are visible") { hasControl(showAgenda) }
        XCTAssertTrue(window.firstResponder === picker, "Changing the pane preserves focus on the section picker")

        let search = try XCTUnwrap(window.toolbar?.items.compactMap { ($0 as? NSSearchToolbarItem)?.searchField }.first)
        XCTAssertTrue(window.makeFirstResponder(search))
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        let calendarRows = String(localized: "Calendar rows", bundle: .equinox)
        editor.insertText(calendarRows, replacementRange: editor.selectedRange())
        try await waitUntil("Search also finds controls in another pane") { hasControl(calendarRows) && !hasControl(showAgenda) }
        // The results enter the accessibility tree before the search toolbar finishes updating.
        try await waitForLayout(window)
        editor.selectAll(nil)
        editor.insertText(String(localized: "Thursday", bundle: .equinox), replacementRange: editor.selectedRange())
        try await waitForLayout(window)
        XCTAssertTrue(hasControl(calendarRows), "Searching a weekday must show the calendar controls")
        for day in state.displayCalendar.standaloneWeekdaySymbols {
            XCTAssertEqual(AppearancePane.allCases.filter { $0.matches(day) }, [.calendar], day)
        }
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        try await waitUntil("Clearing search restores Agenda") { hasControl(showAgenda) && !hasControl(calendarRows) }

        state.panel.settingsTab = .general
        try await waitUntil("The appearance pane closed") { segment(.agenda) == nil }
        state.panel.settingsTab = .appearance
        try await waitUntil("Returning to Appearance restores Agenda") { hasControl(showAgenda) }
        let selected = try XCTUnwrap(segment(.agenda) as? NSObject)
        XCTAssertEqual(selected.value(forKey: "accessibilityValue") as? Int, 1)
    }

    func testAppearanceSegmentsRemainInsideSettingsContent() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        let width = SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth
        let view = NSHostingView(rootView: AppearanceSettingsTab(searchText: "Theme", prefs: prefs, selectedPane: .constant(.panel)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.frame = NSRect(x: 0, y: 0, width: width, height: 400)
        func segmentedControls(in parent: NSView) -> [NSSegmentedControl] {
            parent.subviews.flatMap { child in
                (child as? NSSegmentedControl).map { [$0] } ?? segmentedControls(in: child)
            }
        }
        var firstPositions: [CGFloat]?
        for size in SizePreference.allCases {
            prefs.sizePreference = size.rawValue
            try await waitForLayout(window)
            let frames = segmentedControls(in: view).map { $0.convert($0.bounds, to: view) }
            XCTAssertEqual(frames.count, 3)
            for frame in frames {
                XCTAssertGreaterThanOrEqual(frame.minX, SettingsDesign.detailPadding - 1)
                XCTAssertLessThanOrEqual(frame.maxX, width - SettingsDesign.detailPadding + 1,
                                         "Segmented options must not overflow their row: \(frame)")
            }
            let positions = frames.map(\.midY).sorted()
            if let firstPositions {
                XCTAssertEqual(positions, firstPositions, "Changing size must not move controls under the pointer")
            } else {
                firstPositions = positions
            }
        }

        let trailingInset = try XCTUnwrap(segmentedControls(in: view).map { width - $0.convert($0.bounds, to: view).maxX }.min())
        let extraWidth = SettingsDesign.sidebarWidth
        let wide = SettingsDesign.maxSectionWidth + 2 * SettingsDesign.detailPadding + extraWidth
        window.setContentSize(NSSize(width: wide, height: view.bounds.height))
        try await waitForLayout(window)
        let expanded = segmentedControls(in: view).map { $0.convert($0.bounds, to: view) }
        XCTAssertEqual(expanded.count, 3)
        for frame in expanded {
            XCTAssertEqual(wide - frame.maxX, trailingInset + extraWidth / 2, accuracy: 1,
                           "Extra space must be shared between the two margins of the settings column")
        }
    }

    func testWeekdayCheckboxesFollowWeekStartInOneAndTwoRows() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        let available = SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth
            - 2 * (SettingsDesign.detailPadding + EquinoxDesign.spacingMD)
        let otherDay = 1 << 2
        for (width, firstColumnOnLastRow) in [(available, 0), (available / 2, 4)] {
            let view = NSHostingView(rootView: WeekendHighlightPicker(preferences: prefs)
                .frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true))
            let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.orderOut(nil); window.contentView = nil }
            window.makeKeyAndOrderFront(nil)
            for start in [0, 1, 6] {
                prefs.weekStartWeekday = start
                prefs.highlightedWeekdays = otherDay
                try await waitForLayout(window)
                let day = weekdayForColumn(startDOW: start, col: firstColumnOnLastRow)
                let point = NSPoint(x: EquinoxDesign.spacingSM, y: EquinoxDesign.toolbarButtonSize / 2)
                for expected in [otherDay | (1 << day), otherDay] {
                    try click(at: point, in: window)
                    try await waitUntil("Only the chosen weekday changes") { prefs.highlightedWeekdays == expected }
                }
            }
        }
    }

    func testMenuBarDateSwitchPreservesFormatAndClock() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        prefs.isIconHidden = false
        prefs.showMonthInIcon = true
        prefs.showDayOfWeekInIcon = true
        prefs.menuBarIconType = MenuBarIconStyle.classic.rawValue
        prefs.clockFormat = "HH:mm"
        prefs.showMeetingIndicator = false

        let width = SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: SettingsDesign.windowMinHeight),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.orderOut(nil); window.contentView = nil }
        let view = NSHostingView(rootView: AppearanceSettingsTab(searchText: "Clock format", prefs: prefs, selectedPane: .constant(.menuBar)))
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        func switches(in parent: NSView) -> [NSSwitch] {
            parent.subviews.flatMap { child in
                (child as? NSSwitch).map { [$0] } ?? switches(in: child)
            }
        }
        let dateSwitch = try XCTUnwrap(switches(in: view).first { $0.state == .on })
        let frame = dateSwitch.convert(dateSwitch.bounds, to: nil)
        for hidden in [true, false] {
            try click(at: NSPoint(x: frame.midX, y: frame.midY), in: window)
            try await waitUntil("Date visibility changes") { prefs.isIconHidden == hidden }
            try await waitForLayout(window)
            XCTAssertTrue(prefs.showMonthInIcon && prefs.showDayOfWeekInIcon)
            XCTAssertEqual(prefs.menuBarIconType, MenuBarIconStyle.classic.rawValue)
            XCTAssertEqual(prefs.clockFormat, "HH:mm")
            XCTAssertFalse(prefs.showMeetingIndicator)
        }
    }

    func testDrawersAcrossSizesBackgroundsAndAppearances() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let event = context.event(start: context.now, title: "Very long event title — Обсуждение запуска новой версии приложения и планов команды",
                                  location: "Long meeting location — Переговорная на четвёртом этаже")
        let day = CalendarDate(date: event.startDate, calendar: state.calendar)
        context.showWorkEvents([event], on: day)
        await state.events.syncFromCalendarStore()
        for size in SizePreference.allCases {
            state.preferences.sizePreference = size.rawValue
            let metrics = SizeMetrics.metrics(for: size)
            for background in [BackgroundStyle.glass, .solid] {
                state.preferences.backgroundStyle = background.rawValue
                for scheme in [ColorScheme.light, .dark] {
                    state.panel.isNewEventSheetPresented = true
                    try await check(MainPanelView(appState: state).environment(\.colorScheme, scheme),
                                    width: metrics.panelWidth + metrics.sheetWidth, height: 850, scheme: scheme,
                                    name: "drawer-create-\(size)-\(background)-\(scheme)")
                    state.panel.isNewEventSheetPresented = false
                    state.panel.selectedEvent = event
                    state.panel.isEventDetailPresented = true
                    try await check(MainPanelView(appState: state).environment(\.colorScheme, scheme),
                                    width: metrics.panelWidth + metrics.sheetWidth, height: 850, scheme: scheme,
                                    name: "drawer-details-\(size)-\(background)-\(scheme)")
                    XCTAssertTrue(state.panel.isEventDetailPresented)
                    state.dismissEventDrawer()
                }
            }
        }
    }

    func testCalendarNoticesKeepDayTargetsAnchoredToMonthNavigation() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        context.showWorkEvents([], on: day)
        await context.finishInitialization()
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let view = NSHostingView(rootView: MainPanelView(appState: state).fixedSize())
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        let dayLabel = EquinoxFormatters.fullDate(day, locale: try XCTUnwrap(state.displayCalendar.locale))

        func offsetFromToolbar() async throws -> CGFloat {
            window.setContentSize(view.fittingSize)
            try await waitForLayout(window)
            let nodes = accessibilityDescendants(of: view)
            let previous = String(localized: "Previous month", bundle: .equinox)
            let button = try XCTUnwrap(nodes.first { $0.accessibilityLabel?() == previous })
            let cell = try XCTUnwrap(nodes.first { $0.accessibilityLabel?() == dayLabel })
            let toolbar = try XCTUnwrap(button.accessibilityFrame?())
            let date = try XCTUnwrap(cell.accessibilityFrame?())
            return toolbar.midY - date.midY
        }

        let initial = try await offsetFromToolbar()
        state.panel.presentFeedback(.error(.reported("The event could not be saved.")))
        let withFeedback = try await offsetFromToolbar()
        XCTAssertEqual(withFeedback, initial, accuracy: 1)
        state.dismissPanelFeedback()
        state.events.calendarAccessStatus = .notDetermined
        let withoutAccess = try await offsetFromToolbar()
        XCTAssertEqual(withoutAccess, initial, accuracy: 1)
        XCTAssertEqual(context.store.accessRequestCount, 0, "Opening and reading the calendar cannot request permission")
    }

    func testPermissionLoadingEmptyAndErrorSurfaces() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        var hiddenCalendar = try XCTUnwrap(CalendarTestContext.workCalendarEntries.first?.calendar)
        hiddenCalendar.isSelected = false
        let range = AgendaDisplayRange.initialRange(anchor: state.events.todayDate)
        let loadedDays = IndexSet(integersIn: range.first.julian..<(range.last.julian + 1))
        let scenarios: [(String, CalendarStoreSnapshot, Bool)] = [
            ("not-determined", StubCalendarEventStore.snapshot(status: .notDetermined), false),
            ("write-only", StubCalendarEventStore.snapshot(status: .writeOnly), false),
            ("denied", StubCalendarEventStore.snapshot(status: .denied), false),
            ("restricted", StubCalendarEventStore.snapshot(status: .restricted), false),
            ("loading", StubCalendarEventStore.snapshot(status: .authorized, hasCompletedInitialLoad: false), true),
            ("empty", StubCalendarEventStore.snapshot(status: .authorized, hasSelectedCalendars: false), false),
            ("hidden", StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: [.calendar(hiddenCalendar)],
                                                       hasSelectedCalendars: false), false),
            ("partial-range", StubCalendarEventStore.snapshot(status: .authorized, fetchedDayJulians: IndexSet(integer: state.events.todayDate.julian)), true),
            ("loaded-empty", StubCalendarEventStore.snapshot(status: .authorized, fetchedDayJulians: loadedDays), true),
            ("initial-error", StubCalendarEventStore.snapshot(status: .authorized, hasCompletedInitialLoad: false,
                                                            lastFetchError: "Initial load failed"), false),
            ("error", StubCalendarEventStore.snapshot(status: .authorized, lastFetchError: "Unable to load calendars. Повторите попытку после восстановления доступа к календарям."), true)
        ]
        for (name, snapshot, showsAgenda) in scenarios {
            context.store.readSnapshot = { snapshot }
            await state.events.syncFromCalendarStore()
            state.events.shouldShowLoadingIndicator = name == "loading"
            let accessButton = NSHostingView(rootView: CalendarAccessButton(appState: state))
            XCTAssertEqual(accessButton.fittingSize.width > 0, snapshot.accessStatus != .restricted,
                           "A system restriction cannot be changed in Calendar privacy settings")
            for size in SizePreference.allCases {
                state.preferences.sizePreference = size.rawValue
                let metrics = SizeMetrics.metrics(for: size)
                let agendaHeight: CGFloat = 180
                if snapshot.accessStatus == .notDetermined {
                    // The panel asks AppKit for its fitting height before it resizes the window.
                    let proposal = ProposedViewSize(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding, height: 0)
                    let text = try renderedText(in: PanelStateOverlay(appState: state), proposal: proposal)
                    let disclosure = String(localized: "Equinox reads your calendars to show events and lets you create and delete events when you choose.",
                                            bundle: .equinox, comment: "Permission banner body")
                    let fullText = try renderedText(in: Text(verbatim: disclosure).font(.caption).fixedSize())
                    XCTAssertFalse(fullText.isEmpty)
                    XCTAssertTrue(text.contains(fullText), "\(size): \(text)")
                    let nextStep = try renderedText(in: Text(CalendarAccessButton.requestExplanation).fixedSize())
                    XCTAssertTrue(text.contains(nextStep), "\(size): \(text)")
                }
                if name == "empty" || name == "hidden" {
                    let proposal = ProposedViewSize(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding, height: 0)
                    let text = try renderedText(in: PanelStateOverlay(appState: state), proposal: proposal)
                    let open = try renderedText(in: Text(String(localized: "Open Calendar", bundle: .equinox)).fixedSize())
                    let choose = try renderedText(in: Text(String(localized: "Choose Calendars…", bundle: .equinox)).fixedSize())
                    XCTAssertTrue(text.contains(name == "empty" ? open : choose), "\(name), \(size): \(text)")
                    XCTAssertFalse(text.contains(name == "empty" ? choose : open), "\(name), \(size): \(text)")
                }
                if name == "partial-range" || name == "loaded-empty" || name == "error" {
                    let text = try renderedText(in: AgendaView(appState: state, metrics: metrics, height: AgendaLayout.minHeight)
                        .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
                    let empty = String(localized: "No events", bundle: .equinox, comment: "Agenda empty day")
                    let unavailable = String(localized: "Events unavailable", bundle: .equinox, comment: "Refresh failed")
                    let loading = try renderedText(in: Text(String(localized: "Loading events", bundle: .equinox)).fixedSize())
                    // PDFKit can map identical Cyrillic glyphs to alternate Unicode scalars.
                    let retry = try renderedText(in: Text(String(localized: "Retry", bundle: .equinox,
                                                                 comment: "Retry loading events")).fixedSize())
                    let extend = try renderedText(in: Text(String(localized: "Show next 30 days", bundle: .equinox,
                                                                  comment: "Extend empty agenda range")).fixedSize())
                    XCTAssertEqual(text.contains(empty), name == "loaded-empty", "\(size): \(text)")
                    XCTAssertEqual(text.contains(unavailable), name == "error", "\(size): \(text)")
                    XCTAssertEqual(text.contains(loading), name == "partial-range", "\(size): \(text)")
                    XCTAssertEqual(text.contains(retry), name == "error", "\(size): \(text)")
                    XCTAssertEqual(text.contains(extend), name == "loaded-empty", "\(size): \(text)")
                }
                let agenda = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: agendaHeight))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: metrics.panelWidth, height: 250),
                                      styleMask: [.borderless], backing: .buffered, defer: true)
                window.contentView = agenda
                defer { window.contentView = nil }
                agenda.layoutSubtreeIfNeeded()
                await Task.yield()
                agenda.layoutSubtreeIfNeeded()
                XCTAssertEqual(agenda.fittingSize.height, showsAgenda ? agendaHeight + EquinoxDesign.sectionSpacing : 0,
                               accuracy: 1, "Agenda visibility and reserved height: \(name), \(size)")
                for scheme in [ColorScheme.light, .dark] {
                    try await check(MainPanelView(appState: state).environment(\.colorScheme, scheme),
                                    width: SizeMetrics.metrics(for: size).panelWidth, height: 900, scheme: scheme,
                                    name: "state-\(name)-\(size)-\(scheme)")
                }
            }
        }
    }

    func testAgendaDistinguishesEventsInSameNamedCalendars() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let day = state.events.todayDate
        let calendars = [("work", "Exchange"), ("other", "iCloud")].map { id, source in
            SelectableCalendar(id: id, title: "Work", sourceTitle: source, isSelected: true,
                colorRed: 0.2, colorGreen: 0.5, colorBlue: 0.8, colorAlpha: 1, allowsContentModifications: true)
        }
        let start = context.now.addingTimeInterval(3600)
        let end = start.addingTimeInterval(3600)
        let sources = calendars.map { calendar in
            let fields = EventKitEventFields(eventIdentifier: "shared-invitation", calendarItemIdentifier: "item-" + calendar.id,
                title: "Планирование", location: "Переговорная", notes: nil, url: nil, startDate: start, endDate: end,
                isAllDay: false, calendarIdentifier: calendar.id, calendarTitle: calendar.title, isRecurring: true,
                allowsContentModifications: true, participationRawValue: nil, originalOccurrenceDate: start)
            return DayEventSource(fields: fields, calendarColorRed: 0.2, calendarColorGreen: 0.5,
                                  calendarColorBlue: 0.8, calendarColorAlpha: 1)
        }
        let built = await DayEventBuilder.buildDayEvents(from: sources, rangeStart: start, rangeEnd: end,
                                                         calendar: state.calendar, resolveNativeJoinURL: { _ in nil })
        let events = try XCTUnwrap(built[day.date(in: state.calendar)])
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(Set(events.map(\.id)).count, 2)
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: events], calendarEntries: calendars.map(CalendarListEntry.calendar))
        }
        await state.events.syncFromCalendarStore()
        state.preferences.showDaysWithNoEvents = false
        state.preferences.showLocation = true
        let metrics = SizeMetrics.metrics(for: .small)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: 220)
            .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        for event in events {
            let name = event.calendarIdentifier == "work" ? "Work (Exchange)" : "Work (iCloud)"
            try await waitForLayout(window)
            let rows = accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == .button }
            let row = try XCTUnwrap(rows.first { $0.accessibilityLabel?()?.contains(name) == true }, name)
            XCTAssertTrue(row.accessibilityHelp?()?.contains(name) == true)
            XCTAssertTrue(row.accessibilityLabel?()?.contains("Переговорная") == true)
            let duration = try XCTUnwrap(EquinoxFormatters.eventDurationLabel(for: event, calendar: state.calendar))
            XCTAssertTrue(row.accessibilityHelp?()?.contains(duration) == true)
            XCTAssertTrue(row.accessibilityLabel?()?.contains(duration) == true)
            XCTAssertEqual(row.accessibilityPerformPress?(), true)
            try await waitUntil("The row opens the matching event") { state.panel.eventInDetailDrawer == event }
            state.dismissEventDrawer()
        }
    }

    func testAllDayDisclosureOnlyCollapsesTheChosenDaysRows() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let calendar = state.calendar
        let today = state.events.todayDate
        let tomorrow = today.addingDays(1)
        let thirdDay = today.addingDays(2)
        let midnight = today.date(in: calendar)
        let end = thirdDay.addingDays(1).date(in: calendar)
        let birthday = context.event(start: midnight, title: "Birthday", isAllDay: true)
        let holiday = context.event(start: tomorrow.date(in: calendar), title: "Holiday", isAllDay: true)
        let review = context.event(start: context.now, title: "Review")

        // A timed trip spans three complete days. Its last visible slot is the only item on that date.
        let trip = EventKitEventFields(eventIdentifier: "trip", calendarItemIdentifier: "trip", title: "Trip",
            location: nil, notes: nil, url: nil, startDate: midnight.addingTimeInterval(-3600),
            endDate: end.addingTimeInterval(3600), isAllDay: false, calendarIdentifier: "work", calendarTitle: "Work",
            isRecurring: false, allowsContentModifications: true, participationRawValue: nil)
        let source = DayEventSource(fields: trip, calendarColorRed: 0.2, calendarColorGreen: 0.5,
                                    calendarColorBlue: 0.8, calendarColorAlpha: 1)
        let slots = await DayEventBuilder.buildDayEvents(from: [source], rangeStart: midnight, rangeEnd: end,
                                                        calendar: calendar, resolveNativeJoinURL: { _ in nil })
        let rows = try [today: [birthday] + XCTUnwrap(slots[midnight]) + [review],
                        tomorrow: [holiday] + XCTUnwrap(slots[tomorrow.date(in: calendar)]),
                        thirdDay: XCTUnwrap(slots[thirdDay.date(in: calendar)])]
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: rows, calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        await context.finishInitialization()
        state.preferences.showDaysWithNoEvents = false
        state.goToToday()
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: 480)
            .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        func disclosures() -> [AnyObject] {
            accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == .disclosureTriangle }
        }
        func eventButtons(_ title: String) -> [AnyObject] {
            accessibilityDescendants(of: view).filter {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?()?.hasPrefix(title + ",") == true
            }
        }
        let allDay = String(localized: "All-day", bundle: .equinox)
        XCTAssertEqual(disclosures().count, 2, "A day with a single full-day slot has no disclosure")
        let first = try XCTUnwrap(disclosures().first)
        XCTAssertEqual(first.accessibilityLabel?(), [allDay, EquinoxFormatters.eventCount(2)].joined(separator: ", "))
        XCTAssertEqual(eventButtons(trip.title).count, 3)
        XCTAssertTrue(try XCTUnwrap(eventButtons(birthday.title).first).accessibilityLabel?()?.contains(allDay) == true)
        let grouped = try XCTUnwrap(eventButtons(birthday.title).first?.accessibilityFrame?())
        let timed = try XCTUnwrap(eventButtons(review.title).first?.accessibilityFrame?())
        XCTAssertEqual(grouped.minX, timed.minX + metrics.agendaTimeColumnWidth, accuracy: 1)
        let frame = try XCTUnwrap(first.accessibilityFrame?())
        let point = window.convertPoint(fromScreen: NSPoint(x: frame.maxX - EquinoxDesign.spacingSM, y: frame.midY))
        try click(at: point, in: window)
        try await waitUntil("A click at the trailing edge hides only this day's all-day rows") {
            eventButtons(birthday.title).isEmpty && eventButtons(trip.title).count == 2
        }
        XCTAssertEqual(eventButtons(holiday.title).count, 1)
        XCTAssertEqual(eventButtons(review.title).count, 1)
        XCTAssertEqual(state.events.selectedDate, today)
        XCTAssertNil(state.panel.eventInDetailDrawer)

        XCTAssertEqual(try XCTUnwrap(disclosures().first).accessibilityPerformPress?(), true)
        try await waitUntil("The native disclosure can restore all the rows") { eventButtons(trip.title).count == 3 }
        XCTAssertEqual(try XCTUnwrap(eventButtons(birthday.title).first).accessibilityPerformPress?(), true)
        try await waitUntil("The restored row opens the matching inspector") { state.panel.eventInDetailDrawer == birthday }
        XCTAssertTrue(context.store.operations.isEmpty)
    }

    func testAgendaHighlightsTheImminentCallWhenTheLocalDateSkipsOrMovesBackward() async throws {
        let restore = enableManualAccessibility()
        defer { restore() }
        // Both calls start ten real minutes later, on a civil date other than today or tomorrow.
        for (zone, instant) in [("Pacific/Apia", "2011-12-30T09:55:00Z"),
                                ("America/Goose_Bay", "1987-10-25T03:00:30Z")] {
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: instant))
            let context = try CalendarTestContext(now: now, timeZone: XCTUnwrap(TimeZone(identifier: zone)))
            defer { context.cleanUp() }
            let state = context.appState
            let call = context.event(start: now.addingTimeInterval(600), title: "Project review")
            let day = CalendarDate(date: call.startDate, calendar: state.calendar)
            context.showWorkEvents([call], on: day)
            await context.finishInitialization()
            state.selectDate(day)
            XCTAssertTrue(state.events.shouldShowMeetingIndicator, zone)
            let metrics = SizeMetrics.metrics(for: .small)
            let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: 240)
                .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
            let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.orderOut(nil); window.contentView = nil }
            window.makeKeyAndOrderFront(nil)
            try await waitForLayout(window)
            let label = EquinoxFormatters.joinMeetingLabel(for: call, calendar: state.calendar, calendarTitle: call.calendarTitle)
            let button = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == label
            }, zone)
            XCTAssertGreaterThan(try XCTUnwrap(button.accessibilityFrame?()).width, metrics.toolbarButtonSize + 1, zone)
        }
    }

    func testAgendaDayAndMeetingActionsExposeDistinctAccessibilityTargets() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let metrics = SizeMetrics.metrics(for: .small)
        let inPerson = context.event(start: context.now.addingTimeInterval(-600), title: "Studio", joinURL: nil)
        let meetings = [context.event(start: context.now.addingTimeInterval(600), title: "Design\n \nreview", participationStatus: .pending),
                        context.event(start: context.now.addingTimeInterval(1200), title: "", participationStatus: .unknown)]
        let titles = ["Design review", String(localized: "Untitled event", bundle: .equinox)]
        context.showWorkEvents([inPerson] + meetings, on: state.events.todayDate)
        await state.events.syncFromCalendarStore()
        state.preferences.showDaysWithNoEvents = false
        let content = AgendaView(appState: state, metrics: metrics, height: 240)
            .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let view = NSHostingView(rootView: content)
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        let elements = accessibilityDescendants(of: view)
        let headings = elements.filter { $0.accessibilityRole?()?.rawValue == "AXHeading" }
        XCTAssertEqual(headings.count, 1)
        let heading = try XCTUnwrap(headings.first?.accessibilityLabel?())
        XCTAssertTrue(heading.contains(EquinoxFormatters.eventCount(meetings.count + 1)), heading)

        let buttons = elements.filter { $0.accessibilityRole?() == .button }
        for (event, title) in zip(meetings, titles) {
            let label = event.title.isEmpty
                ? [String(localized: "Join Meeting", bundle: .equinox),
                   EquinoxFormatters.eventInterval(for: event, calendar: state.calendar), event.calendarTitle].joined(separator: ", ")
                : String(format: String(localized: "Join meeting “%@”", bundle: .equinox), title)
            let join = try XCTUnwrap(buttons.first { $0.accessibilityLabel?() == label })
            let frame = try XCTUnwrap(join.accessibilityFrame?())
            // The ongoing in-person event keeps timeline focus; the next video call gets the named action.
            XCTAssertEqual(frame.width > metrics.toolbarButtonSize + 1, event == meetings[0])
            XCTAssertEqual(join.accessibilityValue?() as String?, "Zoom")
            XCTAssertTrue(join.accessibilityHelp?()?.contains(label) == true)
            let row = try XCTUnwrap(buttons.first { $0.accessibilityLabel?()?.hasPrefix(title) == true })
            XCTAssertTrue(row.accessibilityHelp?()?.hasPrefix(title) == true)
            let pending = EventParticipationStatus.pending.detailStatusLabel
            XCTAssertEqual(row.accessibilityLabel?()?.contains(pending), event.participationStatus == .pending)
            XCTAssertEqual(row.accessibilityHelp?()?.contains(pending), event.participationStatus == .pending)
        }
        let row = try XCTUnwrap(buttons.first { $0.accessibilityLabel?()?.hasPrefix(titles[0]) == true })
        let joinTitle = EquinoxFormatters.joinMeetingLabel(for: meetings[0], calendar: state.calendar,
                                                           calendarTitle: meetings[0].calendarTitle)
        func joinFrame() -> NSRect? {
            accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == joinTitle
            }?.accessibilityFrame?()
        }
        let before = try XCTUnwrap(joinFrame())
        XCTAssertEqual(row.accessibilityPerformPress?(), true)
        try await waitUntil("Pressing the row opens that event") { state.panel.eventInDetailDrawer == meetings[0] }
        try await waitForLayout(window)
        XCTAssertEqual(joinFrame(), before, "The same meeting must stay clickable in place when its inspector opens")
    }

    func testEmptyDayHeadingShowsConfirmedStatusAndOpensItsDate() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let today = state.events.todayDate
        let tomorrow = today.addingDays(1)
        func setSnapshot(through day: CalendarDate, failure: String? = nil) {
            let covered = IndexSet(integersIn: today.julian...day.julian)
            context.store.readSnapshot = {
                StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: CalendarTestContext.workCalendarEntries,
                                               lastFetchError: failure, fetchedDayJulians: covered)
            }
        }
        setSnapshot(through: today)
        await context.finishInitialization()
        state.preferences.showDaysWithNoEvents = true
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: 220)
            .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        func heading(for day: CalendarDate) -> AnyObject? {
            let date = EquinoxFormatters.agendaHeader(day, locale: state.displayCalendar.locale ?? .current)
            return accessibilityDescendants(of: view).first {
                $0.accessibilityRole?()?.rawValue == "AXHeading" && $0.accessibilityLabel?()?.contains(date) == true
            }
        }
        let empty = String(localized: "No events", bundle: .equinox)
        let unavailable = String(localized: "Events unavailable", bundle: .equinox)
        XCTAssertTrue(try XCTUnwrap(heading(for: today)?.accessibilityLabel?()).contains(empty))
        XCTAssertFalse(try XCTUnwrap(heading(for: tomorrow)?.accessibilityLabel?()).contains(empty))
        XCTAssertEqual(heading(for: today)?.isAccessibilitySelected?(), true)
        XCTAssertEqual(heading(for: tomorrow)?.isAccessibilitySelected?(), false)
        let todayFrame = try XCTUnwrap(heading(for: today)?.accessibilityFrame?())
        let nextFrame = try XCTUnwrap(heading(for: tomorrow)?.accessibilityFrame?())
        XCTAssertLessThan(abs(todayFrame.midY - nextFrame.midY), 2 * metrics.toolbarButtonSize)

        setSnapshot(through: today, failure: "Calendar refresh failed")
        await state.events.syncFromCalendarStore()
        try await waitUntil("The selected day reports the failed read") {
            heading(for: today)?.accessibilityLabel?()?.contains(unavailable) == true
        }
        let unloadedDay = try XCTUnwrap(heading(for: tomorrow)?.accessibilityLabel?())
        XCTAssertFalse(unloadedDay.contains(empty))
        XCTAssertFalse(unloadedDay.contains(unavailable))
        setSnapshot(through: tomorrow)
        await state.events.syncFromCalendarStore()
        try await waitUntil("A consecutive empty day still reports its full status before selection") {
            heading(for: tomorrow)?.accessibilityLabel?()?.contains(empty) == true
        }
        state.selectDate(tomorrow)
        try await waitUntil("Tomorrow is confirmed empty") { heading(for: tomorrow)?.accessibilityLabel?()?.contains(empty) == true }
        try await waitForLayout(window)
        XCTAssertEqual(heading(for: today)?.isAccessibilitySelected?(), false)
        XCTAssertEqual(heading(for: tomorrow)?.isAccessibilitySelected?(), true)
        let button = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == state.panel.newEventAction.title
        })
        let buttonFrame = try XCTUnwrap(button.accessibilityFrame?())
        let selectedFrame = try XCTUnwrap(heading(for: tomorrow)?.accessibilityFrame?())
        XCTAssertEqual(selectedFrame.midY, buttonFrame.midY, accuracy: 3)
        XCTAssertEqual(button.accessibilityPerformPress?(), true)
        try await waitUntil("Create opens on the selected empty day") {
            state.panel.isNewEventSheetPresented && state.panel.newEventInitialDate == tomorrow
        }
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
    }

    func testTodayClockUpdatesInTheDayHeadingWithoutMovingEventRows() async throws {
        var instant = Date(timeIntervalSince1970: 1_789_214_400)
        let context = try CalendarTestContext(clock: { instant })
        defer { context.cleanUp() }
        let state = context.appState
        let past = context.event(start: instant.addingTimeInterval(-7200), title: "Proofreading", joinURL: nil)
        let next = context.event(start: instant.addingTimeInterval(600), title: "Cover review", location: "Studio", joinURL: nil)
        let today = state.events.todayDate
        let tomorrow = today.addingDays(1)
        let later = context.event(start: tomorrow.date(in: state.calendar).addingTimeInterval(3600))
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [today: [past, next], tomorrow: [later]],
                                           calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        await context.finishInitialization()
        state.preferences.showDaysWithNoEvents = false
        state.preferences.showLocation = true
        state.goToToday()
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let metrics = SizeMetrics.metrics(for: .large)
        let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: AgendaLayout.minHeight)
            .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        func heading(for day: CalendarDate) -> String? {
            let date = EquinoxFormatters.agendaHeader(day, locale: state.displayCalendar.locale ?? .current)
            return accessibilityDescendants(of: view).first {
                $0.accessibilityRole?()?.rawValue == "AXHeading" && $0.accessibilityLabel?()?.contains(date) == true
            }?.accessibilityLabel?()
        }
        func clockLabel() -> String {
            String(format: String(localized: "Current time, %@", bundle: .equinox),
                   EquinoxFormatters.shortTime(instant, timeZone: state.calendar.timeZone))
        }
        func nextRow() -> AnyObject? {
            accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?()?.hasPrefix(next.title) == true
            }
        }
        XCTAssertTrue(try XCTUnwrap(heading(for: today)).contains(clockLabel()))
        let before = try XCTUnwrap(nextRow()?.accessibilityFrame?())
        let viewport = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .scrollArea
        }?.accessibilityFrame?())
        XCTAssertGreaterThanOrEqual(before.minY, viewport.minY - 1)
        XCTAssertLessThanOrEqual(before.maxY, viewport.maxY + 1)
        instant = instant.addingTimeInterval(60)
        state.events.refreshTodayAndMeetingIndicator()
        try await waitUntil("Minute tick updates today's heading") { heading(for: today)?.contains(clockLabel()) == true }
        XCTAssertEqual(nextRow()?.accessibilityFrame?(), before)
        XCTAssertEqual(nextRow()?.accessibilityPerformPress?(), true)
        try await waitUntil("The next meeting opens") { state.panel.eventInDetailDrawer == next }
        instant = next.startDate
        state.events.refreshTodayAndMeetingIndicator()
        try await waitUntil("The heading keeps time while the meeting is in progress") { heading(for: today)?.contains(clockLabel()) == true }
        XCTAssertEqual(state.panel.eventInDetailDrawer, next)
        state.dismissEventDrawer()
        state.selectDate(tomorrow)
        try await waitUntil("Tomorrow's heading appears") { heading(for: tomorrow) != nil }
        XCTAssertFalse(try XCTUnwrap(heading(for: tomorrow)).contains(clockLabel()))
    }

    func testGridTracksTheOpenOccurrenceWithoutChangingTheSelectedDay() async throws {
        let today = CalendarDate(year: 2026, monthIndex: 8, day: 29)
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let first = today.addingDays(1)
        let end = first.addingDays(6)
        let start = first.date(in: calendar)
        let trip = EventKitEventFields(eventIdentifier: "trip", calendarItemIdentifier: "trip", title: "Workshop",
            location: nil, notes: nil, url: nil, startDate: start, endDate: end.date(in: calendar),
            isAllDay: true, calendarIdentifier: "work", calendarTitle: "Work", isRecurring: true,
            allowsContentModifications: true, participationRawValue: nil, originalOccurrenceDate: start)
        let source = DayEventSource(fields: trip, calendarColorRed: 0.2, calendarColorGreen: 0.5,
                                    calendarColorBlue: 0.8, calendarColorAlpha: 1)
        let slots = await DayEventBuilder.buildDayEvents(from: [source], rangeStart: start, rangeEnd: trip.endDate,
                                                        calendar: calendar, resolveNativeJoinURL: { _ in nil })
        let context = try CalendarTestContext(now: today.date(in: calendar))
        defer { context.cleanUp() }
        let state = context.appState
        let meeting = context.event(start: start.addingTimeInterval(3600), title: "Review")
        var days = Dictionary(uniqueKeysWithValues: slots.map { (CalendarDate(date: $0.key, calendar: calendar), $0.value) })
        days[first, default: []].append(meeting)
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: days, calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        await context.finishInitialization()
        state.preferences.weekStartWeekday = 1
        let restore = enableManualAccessibility()
        defer { restore() }
        let metrics = SizeMetrics.metrics(for: .small)
        let view = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics)
            .frame(width: metrics.panelWidth).fixedSize(horizontal: false, vertical: true))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let locale = try XCTUnwrap(state.displayCalendar.locale)
        let label = String(localized: "Date of the open event", bundle: .equinox)
        func markedDays() -> [String] {
            accessibilityDescendants(of: view).compactMap {
                guard ($0.accessibilityValue?() as String?)?.contains(label) == true else { return nil }
                return $0.accessibilityLabel?()
            }
        }
        let dates = (1...6).map { EquinoxFormatters.fullDate(today.addingDays($0), locale: locale) }
        XCTAssertTrue(markedDays().isEmpty)
        state.presentEventDetails(try XCTUnwrap(days[first]?.first))
        XCTAssertEqual(state.panel.eventInDetailDrawer?.title, trip.title)
        try await waitForLayout(window)
        XCTAssertEqual(markedDays(), dates, "Each occupied day, excluding the midnight end, is marked")
        state.preferences.showEventDots = false
        state.presentEventDetails(meeting)
        try await waitUntil("Switching the inspector updates both the dates and the preview") {
            markedDays() == [dates[0]] && accessibilityDescendants(of: view).contains {
                $0.accessibilityLabel?() == dates[0] && $0.accessibilityHelp?()?.contains(meeting.title) == true
            }
        }
        state.dismissEventDrawer()
        try await waitUntil("Closing the inspector removes its marks") { markedDays().isEmpty }
        XCTAssertEqual(state.events.selectedDate, today)
        XCTAssertTrue(context.store.operations.isEmpty)
    }

    func testSelectingAnotherAgendaRowUpdatesTheOpenInspector() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let first = context.event(start: context.now.addingTimeInterval(3600), title: "Design review")
        let second = context.event(start: context.now.addingTimeInterval(7200), title: "Planning")
        context.showWorkEvents([first, second], on: state.events.todayDate)
        await context.finishInitialization()
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let controller = PanelWindowController(appState: state)
        defer { controller.hide() }
        controller.show(statusItem: item, isPinned: false)
        let window = try XCTUnwrap(controller.window)
        let view = try XCTUnwrap(window.contentView)
        func clickButton(labelStartingWith prefix: String) async throws {
            try await waitForLayout(window)
            let button = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?()?.hasPrefix(prefix) == true
            }, prefix)
            let frame = try XCTUnwrap(button.accessibilityFrame?())
            try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        }

        try await clickButton(labelStartingWith: first.title)
        try await waitUntil("First event opened") { state.panel.eventInDetailDrawer == first }
        try await waitForLayout(window)
        let expanded = window.frame
        try await clickButton(labelStartingWith: second.title)
        try await waitUntil("Clicking the adjacent event replaces the details") { state.panel.eventInDetailDrawer == second }
        try await waitForLayout(window)
        XCTAssertEqual(window.frame, expanded)
        XCTAssertTrue(accessibilityDescendants(of: view).contains { $0.accessibilityLabel?() == second.title })

        let target = try XCTUnwrap(second.deletionTarget)
        var release: CheckedContinuation<Void, Never>?
        defer { release?.resume() }
        context.store.onDelete = { _ in
            await withCheckedContinuation { release = $0 }
            throw CalendarStoreError.readOnlyCalendar
        }
        let deletion = Task { await state.deleteEvent(target) }
        try await waitUntil("The test store is processing the selected event") { release != nil }
        try await waitForLayout(window)
        func firstEventIsAvailable() -> Bool {
            accessibilityDescendants(of: view).contains {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?()?.hasPrefix(first.title) == true
            }
        }
        XCTAssertFalse(firstEventIsAvailable())
        release?.resume()
        release = nil
        let error = await deletion.value
        XCTAssertEqual(error, CalendarStoreError.readOnlyCalendar.localizedDescription)
        try await waitForLayout(window)
        XCTAssertEqual(state.panel.eventInDetailDrawer, second)
        XCTAssertTrue(firstEventIsAvailable())

        try await clickButton(labelStartingWith: String(localized: "New Event", bundle: .equinox))
        try await waitUntil("A new draft opens in the same panel") { state.panel.isNewEventSheetPresented }
        try await waitForLayout(window)
        XCTAssertFalse(state.panel.isEventDetailPresented)
        XCTAssertFalse(accessibilityDescendants(of: view).contains { $0.accessibilityLabel?()?.hasPrefix(first.title) == true })
        XCTAssertTrue(context.store.createdDrafts.isEmpty)
    }

    func testOpenCalendarActionTargetsTheInstalledCalendarApp() async throws {
        var openedURLs: [URL] = []
        let view = NSHostingView(rootView: OpenCalendarLink().fixedSize()
            .environment(\.openURL, OpenURLAction { url in
                openedURLs.append(url)
                return .handled
            }))
        let window = KeyablePanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        try click(at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: window)
        try await waitUntil("Open Calendar forwards the app URL") { !openedURLs.isEmpty }
        XCTAssertEqual(openedURLs.count, 1)
        let url = try XCTUnwrap(openedURLs.first)
        XCTAssertEqual(Bundle(url: url)?.bundleIdentifier, "com.apple.iCal")
    }

    func testCompactAgendaRetriesCurrentRangeBeforeOfferingMoreDays() async throws {
        for size in SizePreference.allCases {
            let context = try CalendarTestContext()
            defer { context.cleanUp() }
            let state = context.appState
            let failure = CalendarStoreError.calendarNotFound.localizedDescription
            context.store.readSnapshot = {
                StubCalendarEventStore.snapshot(status: .authorized, lastFetchError: failure)
            }
            await context.finishInitialization()
            state.panel.isPanelVisible = true
            state.preferences.showsAgenda = true
            state.preferences.showDaysWithNoEvents = false
            state.preferences.sizePreference = size.rawValue
            let metrics = SizeMetrics.metrics(for: size)
            let width = metrics.panelWidth - 2 * EquinoxDesign.panelPadding
            let height = AgendaLayout.minHeight
            let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: height))
            let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height + EquinoxDesign.sectionSpacing),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
            defer { window.orderOut(nil); window.contentView = nil }
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            try await waitForLayout(window)
            XCTAssertEqual(state.events.lastFetchError, .reported(failure))
            XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .none)
            let initial = AgendaDisplayRange.initialRange(anchor: state.events.todayDate)
            let retries = context.store.refetchedRanges.count
            let covered = IndexSet(integersIn: initial.first.julian..<(initial.last.julian + 1))
            context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, fetchedDayJulians: covered) }
            // Both native buttons occupy the bottom centre of the compact agenda.
            let actionPoint = NSPoint(x: width / 2, y: EquinoxDesign.spacingSM + metrics.toolbarButtonSize / 2)
            try click(at: actionPoint, in: window)
            try await waitUntil("Retry reloads the same interval") {
                context.store.refetchedRanges.count > retries && !state.events.isFetchingEvents
            }
            XCTAssertEqual(context.store.refetchedRanges.last?.last, initial.last)
            XCTAssertNil(state.events.lastFetchError)
            try await waitForLayout(window)
            try click(at: actionPoint, in: window)
            try await waitUntil("A successful empty result offers 30 more days") {
                context.store.fetchedRanges.last?.last == AgendaDisplayRange.extendedFuture(from: initial.last)
            }
            XCTAssertEqual(context.store.refetchedRanges.count, retries + 1)
        }
    }

    func testFirstAgendaPresentationKeepsDistantSelectionFetchBounded() async throws {
        for selected in [CalendarDate.minimumSupported,
                         CalendarDate(year: 2060, monthIndex: 5, day: 15),
                         CalendarDate.maximumSupported] {
            let context = try CalendarTestContext()
            defer { context.cleanUp() }
            await context.finishInitialization()
            let state = context.appState
            state.panel.isPanelVisible = true
            state.selectDate(selected)
            let metrics = SizeMetrics.metrics(for: .medium)
            let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: 280))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: metrics.panelWidth, height: 320),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.orderOut(nil); window.contentView = nil }
            window.orderFront(nil)
            view.layoutSubtreeIfNeeded()
            try await waitUntil("Agenda range fetched") {
                !(context.store.fetchedRanges + context.store.refetchedRanges).isEmpty && !state.events.isFetchingEvents
            }

            let ranges = context.store.fetchedRanges + context.store.refetchedRanges
            XCTAssertFalse(ranges.isEmpty)
            for range in ranges {
                XCTAssertLessThanOrEqual(range.first, selected)
                XCTAssertGreaterThanOrEqual(range.last, selected)
                XCTAssertLessThan(range.last.compare(range.first), 200,
                                  "Opening an empty agenda must not fetch all years between today and \(selected)")
            }
            XCTAssertEqual(state.events.selectedDate, selected)
        }
    }

    func testTodayPlacesDayHeaderAtTopOfAgenda() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let today = state.events.todayDate
        var events: [CalendarDate: [DayEvent]] = [:]
        for offset in -5...40 {
            let day = today.addingDays(offset)
            events[day] = (9...13).map { hour in
                context.event(start: day.date(in: state.calendar).addingTimeInterval(Double(hour) * 3600))
            }
        }
        events[today]?.append(context.event(start: context.now.addingTimeInterval(-300)))
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: events, calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        await context.finishInitialization()
        state.panel.isPanelVisible = true
        state.goToNextMonth()
        let initialDay = state.events.selectedDate
        XCTAssertNotEqual(initialDay, today)

        let geometry = AgendaGeometryProbe()
        let metrics = SizeMetrics.metrics(for: .medium)
        let view = NSHostingView(rootView: AgendaView(appState: state, metrics: metrics, height: 280)
            .overlayPreferenceValue(AgendaSectionFramesKey.self) { frames in
                AgendaGeometryRecorder(frames: frames, probe: geometry).allowsHitTesting(false)
            })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: metrics.panelWidth, height: 320),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.orderFront(nil)
        view.layoutSubtreeIfNeeded()
        // Finish initial presentation before testing a separate Today transition.
        // Any frame can arrive while SwiftUI is still positioning the first target.
        try await waitUntil("Initial agenda header aligned and fetch completed") {
            view.layoutSubtreeIfNeeded()
            return !state.events.isFetchingEvents
                && (geometry.frames[initialDay].map { abs($0.minY) <= 1 } ?? false)
        }

        state.goToToday()
        do {
            try await waitUntil("Today header aligned") {
                view.layoutSubtreeIfNeeded()
                return geometry.frames[today].map { abs($0.minY) <= 1 } ?? false
            }
        } catch {
            let evidence = XCTAttachment(string: "Selected: \(state.events.selectedDate); fetching: \(state.events.isFetchingEvents); headers: \(geometry.frames)")
            evidence.name = "today-scroll-state"
            evidence.lifetime = .keepAlways
            add(evidence)
            throw error
        }
        view.layoutSubtreeIfNeeded()
        let header = try XCTUnwrap(geometry.frames[today])
        XCTAssertEqual(header.minY, 0, accuracy: 1, "Today must align its section header with the top of the scroll viewport")
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "today-at-agenda-top"
        attachment.lifetime = .keepAlways
        add(attachment)

        // The first event must remain actionable below the pinned Today header.
        let rowCenterY = EquinoxDesign.sectionSpacing + header.maxY + metrics.agendaRowMinHeight / 2
        let rowPoint = NSPoint(x: metrics.panelWidth / 3,
                              y: view.isFlipped ? rowCenterY : view.bounds.height - rowCenterY)
        let point = view.convert(rowPoint, to: nil)
        // Sample the row's leading edge away from text, the calendar stripe and the pointer.
        let edge = NSRect(x: EquinoxDesign.spacingXS, y: rowPoint.y,
                          width: EquinoxDesign.selectionStrokeWidth, height: EquinoxDesign.selectionStrokeWidth)
        func edgeColor() throws -> NSColor {
            let pixels = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: edge))
            view.cacheDisplay(in: edge, to: pixels)
            return try XCTUnwrap(pixels.colorAt(x: pixels.pixelsWide / 2, y: pixels.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        }
        let normal = try edgeColor()
        try click(at: point, in: window)
        try await waitUntil("Clicking the first Today event opens its details") { state.panel.isEventDetailPresented }
        XCTAssertEqual(state.panel.eventInDetailDrawer?.id, try XCTUnwrap(events[today]?.first).id)
        try await waitForLayout(window)
        let selected = try edgeColor()
        XCTAssertGreaterThan(abs(selected.redComponent - normal.redComponent), 0.25)

        // A different occurrence of the same recurring event must not keep this row selected.
        state.presentEventDetails(try XCTUnwrap(events[today]?.dropFirst().first))
        try await waitForLayout(window)
        XCTAssertEqual(try edgeColor().redComponent, normal.redComponent, accuracy: 0.1)
        state.dismissEventDrawer()
        XCTAssertNil(state.panel.eventInDetailDrawer)
    }

    func testRapidMonthNavigationWithPopulatedAgenda() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let start = CalendarDate(year: 2026, monthIndex: 0, day: 15)
        var events: [CalendarDate: [DayEvent]] = [:]
        for offset in -30...800 {
            let day = start.addingDays(offset)
            events[day] = (9...13).map { hour in
                context.event(start: day.date(in: state.calendar).addingTimeInterval(Double(hour) * 3600))
            }
        }
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: events) }
        await context.finishInitialization()
        state.preferences.showDaysWithNoEvents = true
        state.panel.isPanelVisible = true
        state.selectDate(start)

        let view = NSHostingView(rootView: MainPanelView(appState: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.orderFront(nil)
        view.layoutSubtreeIfNeeded()
        try await waitUntil("Initial agenda fetched") {
            context.store.fetchedRanges.contains { $0.first <= start && $0.last >= start } && !state.events.isFetchingEvents
        }
        let fetchesBeforeNavigation = context.store.fetchedRanges.count

        var frameDurations: [Double] = []
        for _ in 0..<24 {
            let began = Date.timeIntervalSinceReferenceDate
            state.goToNextMonth()
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            frameDurations.append(Date.timeIntervalSinceReferenceDate - began)
            // Keep the burst in one actor turn. Wall-clock pauses make the number
            // of coalesced fetches depend on machine load rather than navigation.
        }
        let finalDay = start.addingMonthsPreservingDay(24)
        try await waitUntil("Final navigation range fetched") {
            context.store.fetchedRanges.contains { $0.first <= finalDay && $0.last >= finalDay } && !state.events.isFetchingEvents
        }
        XCTAssertEqual(state.events.selectedDate, start.addingMonthsPreservingDay(24))
        XCTAssertLessThanOrEqual(context.store.fetchedRanges.count - fetchesBeforeNavigation, 2,
                                 "A burst must load the final month, not fetch and redraw all 24 intermediate agendas")
        let timing = "Month navigation frames (seconds): \(frameDurations); total: \(frameDurations.reduce(0, +)); worst: \(frameDurations.max() ?? 0)"
        print(timing)
        let attachment = XCTAttachment(string: timing)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPanelAndEventSheetsLayoutAcrossSizesAndThemes() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.selectedDate
        let event = context.event(start: day.date(in: state.calendar).addingTimeInterval(11 * 3600),
                                  title: "Обсуждение запуска", location: "Переговорная, 4 этаж", participationStatus: .accepted)
        var events: [CalendarDate: [DayEvent]] = [day: [event]]
        for offset in 1...4 {
            let date = day.addingDays(offset)
            events[date] = [context.event(start: date.date(in: state.calendar), title: "Отпуск", isAllDay: true),
                            context.event(start: date.date(in: state.calendar).addingTimeInterval(13 * 3600), title: "Встреча команды")]
        }
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: events) }
        await context.finishInitialization()
        for size in SizePreference.allCases {
            state.preferences.sizePreference = size.rawValue
            let metrics = SizeMetrics.metrics(for: size)
            for scheme in [ColorScheme.light, .dark] {
                try await check(MainPanelView(appState: state).environment(\.colorScheme, scheme),
                          width: metrics.panelWidth, height: 750, scheme: scheme, name: "panel-\(size)-\(scheme)")
                try await check(NewEventSheet(appState: state, metrics: metrics).environment(\.colorScheme, scheme),
                          width: metrics.sheetWidth, height: 750, scheme: scheme, name: "create-\(size)-\(scheme)")
                try await check(EventDetailView(appState: state, event: event, metrics: metrics).environment(\.colorScheme, scheme),
                          width: metrics.sheetWidth, height: 750, scheme: scheme, name: "details-\(size)-\(scheme)")
                try await check(EventDateCalendar(selection: .constant(event.startDate),
                                                  range: EventDraftDefaults.supportedDateRange(calendar: state.calendar),
                                                  calendar: state.calendar, today: state.events.todayDate, weekStartWeekday: 1, metrics: metrics, onClose: {})
                    .environment(\.colorScheme, scheme),
                                width: metrics.sheetWidth, height: 450, scheme: scheme, name: "date-picker-\(size)-\(scheme)")
            }
        }
    }

    func testFilteredReadOnlyCalendarRespondsAcrossItsRowAndUpdatesTheCount() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let work = try XCTUnwrap(CalendarTestContext.workCalendarEntries.first?.calendar)
        var shared = SelectableCalendar(id: "shared", title: "Shared appointments and availability", sourceTitle: "Local",
                                        isSelected: false, colorRed: 0.3, colorGreen: 0.4, colorBlue: 0.7,
                                        colorAlpha: 1, allowsContentModifications: false)
        let state = context.appState
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: [.source("Local"), .calendar(work), .calendar(shared)])
        }
        context.store.onSelectionChange = { identifier, selected in
            XCTAssertEqual(identifier, shared.id)
            shared.isSelected = selected
        }
        await state.refreshCalendarAccessStatus()

        let restore = enableManualAccessibility()
        defer { restore() }
        let width = SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth
        let view = NSHostingView(rootView: CalendarsSettingsTab(searchText: "shared", appState: state))
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: SettingsDesign.windowMinHeight),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        for selected in [true, false] {
            try await waitForLayout(window)
            let row = try XCTUnwrap(accessibilityDescendants(of: view).first { $0.accessibilityRole?() == .checkBox })
            let frame = try XCTUnwrap(row.accessibilityFrame?())
            XCTAssertGreaterThan(frame.width, width / 2, "The calendar row must respond beyond the checkbox")
            let rowEdge = NSPoint(x: frame.maxX - EquinoxDesign.spacingSM, y: frame.midY)
            try click(at: window.convertPoint(fromScreen: rowEdge), in: window)
            try await waitUntil("Only the filtered calendar changes visibility") {
                state.events.calendarEntries.compactMap(\.calendar).last?.isSelected == selected
            }
            let summary = String(format: String(localized: "Showing %1$lld of %2$lld in the schedule", bundle: .equinox), selected ? 2 : 1, 2)
            let heading = String(format: String(localized: "%lld calendars found", bundle: .equinox),
                                 locale: EquinoxFormatters.appLocale, arguments: [Int64(1)])
            try await waitForLayout(window)
            let elements = accessibilityDescendants(of: view)
            for text in [summary, heading] {
                XCTAssertTrue(elements.contains {
                    $0.accessibilityLabel?() == text ||
                        ($0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == text)
                }, text)
            }
            XCTAssertEqual(state.events.calendarEntries.compactMap(\.calendar).first, work)
        }
    }

    func testCollapsedCalendarAccountRevealsSearchResultsAndRetainsItsOwnVisibilityCount() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        var work = try XCTUnwrap(CalendarTestContext.workCalendarEntries.first?.calendar)
        work.sourceIdentifier = "first-account"
        var printDates = SelectableCalendar(id: "print", title: "Print dates", sourceTitle: work.sourceTitle,
            isSelected: false, colorRed: 0.3, colorGreen: 0.5, colorBlue: 0.6, colorAlpha: 1,
            allowsContentModifications: false, sourceIdentifier: work.sourceIdentifier)
        let home = SelectableCalendar(id: "home", title: "Home", sourceTitle: work.sourceTitle,
            isSelected: true, colorRed: 0.4, colorGreen: 0.6, colorBlue: 0.4, colorAlpha: 1,
            allowsContentModifications: true, sourceIdentifier: "second-account")
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: [
                .source(work.sourceTitle), .calendar(work), .calendar(printDates), .source(home.sourceTitle), .calendar(home)
            ])
        }
        context.store.onSelectionChange = { id, selected in
            XCTAssertEqual(id, printDates.id)
            printDates.isSelected = selected
        }
        await context.finishInitialization()
        let restore = enableManualAccessibility()
        defer { restore() }
        let state = context.appState
        let width = SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: SettingsDesign.windowMinHeight),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: CalendarsSettingsTab(appState: state))
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func controls(_ role: NSAccessibility.Role) -> [AnyObject] {
            accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == role }
        }
        func search(_ query: String) async throws {
            view.rootView = CalendarsSettingsTab(searchText: query, appState: state)
            try await waitForLayout(window)
        }

        XCTAssertEqual(controls(.disclosureTriangle).count, 2, "Accounts with the same name have independent groups")
        XCTAssertEqual(try XCTUnwrap(controls(.disclosureTriangle).first).accessibilityPerformPress?(), true)
        try await waitUntil("Only the other account is expanded") { controls(.checkBox).count == 1 }
        try await search("no-such-calendar")
        XCTAssertTrue(controls(.checkBox).isEmpty)
        try await search(printDates.title)
        XCTAssertTrue(controls(.disclosureTriangle).isEmpty)
        let matches = controls(.checkBox)
        XCTAssertEqual(matches.count, 1)
        let result = try XCTUnwrap(matches.first)
        XCTAssertFalse(context.store.operations.contains("select"))
        XCTAssertEqual(result.accessibilityPerformPress?(), true)
        try await waitUntil("The matching read-only calendar is visible in the schedule") { printDates.isSelected }
        try await search("")
        XCTAssertEqual(controls(.checkBox).count, 1, "Clearing search restores the collapsed account")
        let summary = String(format: String(localized: "Showing %1$lld of %2$lld in the schedule", bundle: .equinox), 2, 2)
        let account = try XCTUnwrap(controls(.disclosureTriangle).first { $0.accessibilityLabel?()?.contains(summary) == true })
        XCTAssertEqual(account.accessibilityPerformPress?(), true)
        try await waitUntil("Both accounts are expanded again") { controls(.checkBox).count == 3 }
        XCTAssertEqual(context.store.operations.filter { $0 == "select" }.count, 1)
    }

    func testCalendarScopeRemainsAvailableWhileScrollingBetweenAccounts() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let entries = ["iCloud", "Exchange"].flatMap { source in
            [CalendarListEntry.source(source)] + (1...12).map { number in
                .calendar(SelectableCalendar(id: "\(source)-\(number)", title: "Project \(number)", sourceTitle: source,
                    isSelected: number != 1, colorRed: 0.3, colorGreen: 0.4, colorBlue: 0.7, colorAlpha: 1,
                    allowsContentModifications: true))
            }
        }
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: entries) }
        await context.finishInitialization()
        let restore = enableManualAccessibility()
        defer { restore() }
        let view = NSHostingView(rootView: CalendarsSettingsTab(appState: context.appState))
        let width = SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: SettingsDesign.windowMinHeight),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        func scope() throws -> AnyObject {
            try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .radioButton && $0.accessibilityLabel?() == CalendarVisibilityFilter.hidden.title
            })
        }
        let before = try XCTUnwrap(scope().accessibilityFrame?())
        let scroll = try XCTUnwrap(firstScrollView(in: view))
        XCTAssertLessThanOrEqual(scroll.convert(scroll.bounds, to: nil).maxY, window.convertFromScreen(before).minY,
                                 "Calendar rows must not scroll underneath the filter")
        let document = try XCTUnwrap(scroll.documentView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.bounds.maxY - scroll.contentSize.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await waitForLayout(window)
        XCTAssertGreaterThan(scroll.documentVisibleRect.minY, 0)
        XCTAssertEqual(try scope().accessibilityFrame?(), before)
        try click(at: window.convertPoint(fromScreen: NSPoint(x: before.midX, y: before.midY)), in: window)
        try await waitUntil("Hidden calendars with matching names identify their accounts") {
            let names = self.accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == .checkBox }
                .compactMap { $0.accessibilityLabel?() }
            return names == ["Project 1 (iCloud)", "Project 1 (Exchange)"]
        }
        XCTAssertFalse(context.store.operations.contains("select"))
    }

    func testCalendarVisibilityFilterSurvivesSearchAndOnlyACheckboxChangesTheSchedule() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let work = try XCTUnwrap(CalendarTestContext.workCalendarEntries.first?.calendar)
        var shared = SelectableCalendar(id: "shared", title: "Shared appointments with visiting partners and project teams",
                                        sourceTitle: "Studio", isSelected: false, colorRed: 0.3, colorGreen: 0.4,
                                        colorBlue: 0.7, colorAlpha: 1, allowsContentModifications: false)
        let state = context.appState
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries:
                [.source(work.sourceTitle), .calendar(work), .source(shared.sourceTitle), .calendar(shared)])
        }
        context.store.onSelectionChange = { id, selected in
            XCTAssertEqual(id, shared.id)
            shared.isSelected = selected
        }
        await context.finishInitialization()
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let width = SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: SettingsDesign.windowMinHeight),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: CalendarsSettingsTab(appState: state))
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)

        func checkboxes() -> [AnyObject] {
            accessibilityDescendants(of: view).filter { $0.accessibilityRole?() == .checkBox }
        }
        func showsText(_ text: String) -> Bool {
            accessibilityDescendants(of: view).contains {
                $0.accessibilityLabel?() == text ||
                    ($0.accessibilityRole?() == .staticText && ($0.accessibilityValue?() as String?) == text)
            }
        }
        func clickControl(_ control: AnyObject) throws {
            let frame = try XCTUnwrap(control.accessibilityFrame?())
            try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        }
        func choose(_ filter: CalendarVisibilityFilter) async throws {
            let segment = try XCTUnwrap(accessibilityDescendants(of: view).first {
                $0.accessibilityRole?() == .radioButton && $0.accessibilityLabel?() == filter.title
            }, filter.title)
            try clickControl(segment)
            try await waitForLayout(window)
        }
        func search(_ query: String) async throws {
            view.rootView = CalendarsSettingsTab(searchText: query, appState: state)
            try await waitForLayout(window)
        }

        XCTAssertLessThanOrEqual(view.fittingSize.width, width + 1, "A long read-only name must fit the settings column")
        XCTAssertEqual(checkboxes().count, 2)
        try await choose(.hidden)
        XCTAssertEqual(checkboxes().count, 1)
        XCTAssertFalse(showsText(work.sourceTitle))
        try await search(shared.sourceTitle)
        XCTAssertEqual(checkboxes().count, 1)
        try await search(work.title)
        XCTAssertTrue(checkboxes().isEmpty)
        XCTAssertTrue(showsText(String(format: String(localized: "No matches in “%@”.", bundle: .equinox),
                                       CalendarVisibilityFilter.hidden.title)))
        let showMatches = String(localized: "Show All Matches", bundle: .equinox)
        let action = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .button && $0.accessibilityLabel?() == showMatches
        })
        try clickControl(action)
        try await waitUntil("All matches uses the same query across visibility filters") { checkboxes().count == 1 }
        try await choose(.hidden)
        XCTAssertTrue(checkboxes().isEmpty)
        try await search("no-such-calendar")
        XCTAssertTrue(showsText(String(localized: "No Results", bundle: .equinox)))
        try await search("")
        XCTAssertEqual(checkboxes().count, 1, "Clearing search preserves the chosen scope")
        XCTAssertFalse(context.store.operations.contains("select"))

        try clickControl(XCTUnwrap(checkboxes().first))
        try await waitUntil("Revealing the last hidden calendar empties the filter") {
            shared.isSelected && checkboxes().isEmpty
        }
        XCTAssertTrue(showsText(String(localized: "All calendars are visible in the schedule.", bundle: .equinox)))
        try await choose(.visible)
        XCTAssertEqual(checkboxes().count, 2)
        XCTAssertEqual(context.store.operations.filter { $0 == "select" }.count, 1)
    }

    func testSettingsSwitchRespondsToItsLabelAndTrailingControl() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        @Bindable var prefs = context.appState.preferences
        let title = String(localized: "Show agenda", bundle: .equinox)
        let row = SettingsLabeledToggle(title: title, isOn: $prefs.showsAgenda)
            .padding(EquinoxDesign.spacingLG)
            .frame(width: SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth)
        let restoreAccessibility = enableManualAccessibility()
        defer { restoreAccessibility() }
        let view = NSHostingView(rootView: row)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil); window.contentView = nil }
        window.center()
        window.makeKeyAndOrderFront(nil)
        try await waitForLayout(window)
        let bounds = view.convert(view.bounds, to: nil)
        XCTAssertTrue(prefs.showsAgenda)
        try click(at: NSPoint(x: EquinoxDesign.spacingLG * 3, y: bounds.midY), in: window)
        try await waitUntil("Clicking the label turns the setting off") { !prefs.showsAgenda }
        try await waitForLayout(window)
        let switches = accessibilityDescendants(of: view).filter { $0.accessibilityLabel?() == title }
        XCTAssertEqual(switches.count, 1)
        let frame = try XCTUnwrap(switches.first?.accessibilityFrame?())
        try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: window)
        try await waitUntil("Clicking the switch turns the setting on") { prefs.showsAgenda }
    }

    func testEverySettingsTabLayoutsWithInjectedApplicationState() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        for tab in SettingsTab.allCases {
            for scheme in [ColorScheme.light, .dark] {
                context.appState.panel.settingsTab = tab
                try await check(SettingsView(appState: context.appState)
                    .environment(\.colorScheme, scheme),
                          width: 850, height: 700, scheme: scheme, name: "settings-\(tab)-\(scheme)")
                XCTAssertEqual(context.appState.panel.settingsTab, tab)
            }
        }
    }

    private func assertNoDestructiveDefault(in sheet: NSWindow) throws {
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertFalse(sheet.performKeyEquivalent(with: key), "Return must not confirm deletion or reset")
        XCTAssertNotNil(sheet.sheetParent)
    }

    private func formPicker(titled title: String, in view: NSView) -> AnyObject? {
        accessibilityDescendants(of: view).first {
            guard $0.accessibilityRole?() == .popUpButton else { return false }
            let titleElement = $0.accessibilityTitleUIElement?() as AnyObject?
            return (titleElement?.accessibilityValue?() as String?) == title
        }
    }

    private func openDurationMenu(_ picker: AnyObject, in window: NSWindow, viaAccessibility: Bool = false) async throws -> NSMenu {
        let frame = try XCTUnwrap(picker.accessibilityFrame?())
        XCTAssertGreaterThanOrEqual(frame.height, 20, "The native pop-up button needs a usable click target")
        let observer = OpenedMenuCapture()
        NotificationCenter.default.addObserver(observer, selector: #selector(OpenedMenuCapture.didOpen(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(observer) }
        if viaAccessibility {
            _ = picker.accessibilityPerformPress?()
        } else {
            try click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.maxY - 2)), in: window)
        }
        try await waitUntil("Duration choices open") { observer.menu != nil }
        return try XCTUnwrap(observer.menu)
    }

    private func contextMenu(at point: NSPoint, in view: NSView, window: NSWindow) throws -> NSMenu {
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: click))
        menu.update()
        return menu
    }

    private func eventActions(in view: NSView, window: NSWindow) async throws -> NSMenu {
        try await waitForLayout(window)
        let label = String(localized: "Event actions", bundle: .equinox)
        let control = try XCTUnwrap(accessibilityDescendants(of: view).first {
            $0.accessibilityRole?() == .menuButton && $0.accessibilityHelp?() == label
        }, label)
        let menuTitle = (control as? NSObject)?.value(forKey: "accessibilityTitle")
        XCTAssertEqual((menuTitle as? NSAttributedString)?.string ?? menuTitle as? String, label)
        let observer = OpenedMenuCapture()
        NotificationCenter.default.addObserver(observer, selector: #selector(OpenedMenuCapture.didOpen(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(observer) }
        // The graphics host can be inactive after a sheet closes. Press the actual menu control in its window.
        XCTAssertEqual(control.accessibilityPerformPress?(), true, label)
        try await waitUntil("Event actions opened") { observer.menu != nil }
        return try XCTUnwrap(observer.menu)
    }

    private func chooseEventAction(_ title: String, in view: NSView, window: NSWindow) async throws {
        let menu = try await eventActions(in: view, window: window)
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == title }))
    }

    private func datePickerShows(_ day: CalendarDate, in popover: NSWindow, locale: Locale, relativeLabel: String? = nil) -> Bool {
        guard let content = popover.contentView else { return false }
        let title = [relativeLabel, EquinoxFormatters.fullDate(day, locale: locale)].compactMap { $0 }.joined(separator: ". ")
        return accessibilityDescendants(of: content).contains {
            $0.accessibilityRole?() == .staticText && $0.accessibilityValue?() as String? == title
        }
    }

    private func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = firstScrollView(in: child) { return scroll }
        }
        return nil
    }

    private func enableManualAccessibility() -> () -> Void {
        let application = AXUIElementCreateApplication(getpid())
        let attribute = "AXManualAccessibility" as CFString
        var previous: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(application, attribute, &previous)
        AXUIElementSetAttributeValue(application, attribute, kCFBooleanTrue)
        return { AXUIElementSetAttributeValue(application, attribute, previous ?? kCFBooleanFalse) }
    }

    private func accessibilityDescendants(of node: AnyObject) -> [AnyObject] {
        (node.accessibilityChildren?() ?? []).flatMap { child in
            [child as AnyObject] + accessibilityDescendants(of: child as AnyObject)
        }
    }

    private func click(at point: NSPoint, in window: NSWindow, count: Int = 1, beforeMouseUp: (() -> Void)? = nil) throws {
        func event(_ type: NSEvent.EventType, number: Int, pressure: Float) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: number, clickCount: count, pressure: pressure))
        }
        let down = try event(.leftMouseDown, number: 0, pressure: 1)
        let up = try event(.leftMouseUp, number: 1, pressure: 0)
        // AppKit tracking controls consume the queued release during mouseDown.
        // SwiftUI controls can return immediately and receive it in the next event dispatch.
        NSApp.postEvent(up, atStart: true)
        window.sendEvent(down)
        if let queued = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
            beforeMouseUp?()
            window.sendEvent(queued)
        }
    }

    private func waitForLayout(_ window: NSWindow) async throws {
        let clock = ContinuousClock()
        var lastChange = clock.now
        var previous: [NSRect] = []
        try await waitUntil("Window and hosted content layout settled") {
            window.contentView?.layoutSubtreeIfNeeded()
            if let content = window.contentView { disableAutomaticTextServices(in: content) }
            if let editor = window.fieldEditor(false, for: nil) { disableAutomaticTextServices(in: editor) }
            window.displayIfNeeded()
            let frames = [window.frame, window.contentView?.frame ?? .zero,
                          NSRect(origin: .zero, size: window.contentView?.fittingSize ?? .zero)]
            if frames != previous {
                previous = frames
                lastChange = clock.now
            }
            return lastChange.duration(to: clock.now) >= .milliseconds(100)
        }
    }

    private func draftPanel(for state: AppState) -> NSView {
        // Disable checking before SwiftUI creates the field editor. Otherwise AppKit
        // can synchronously run pending Data Detectors when the draft loses focus.
        NSHostingView(rootView: MainPanelView(appState: state).environment(\.autocorrectionDisabled, true))
    }

    private func disableAutomaticTextServices(in view: NSView) {
        // Layout fixtures must not depend on the desktop spell checker or Data
        // Detectors. AppKit can otherwise block on those external services while
        // checking synthetic form text. Keep the production editor unchanged.
        if let editor = view as? NSTextView {
            if editor.enabledTextCheckingTypes != 0 { editor.enabledTextCheckingTypes = 0 }
            if editor.isAutomaticTextCompletionEnabled { editor.isAutomaticTextCompletionEnabled = false }
        }
        view.subviews.forEach { disableAutomaticTextServices(in: $0) }
    }

    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(3),
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() {
            guard clock.now < deadline else {
                XCTFail("Timed out: \(description)", file: file, line: line)
                throw SurfaceWaitError.timeout
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private enum SurfaceWaitError: Error { case timeout }

    private func check<Content: View>(_ content: Content, width: CGFloat, height: CGFloat, scheme: ColorScheme, name: String) async throws {
        let view = NSHostingView(rootView: content.background {
            EquinoxSurface(style: .solid, showsBorder: false).environment(\.colorScheme, scheme)
        })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = view
        defer { window.contentView = nil }
        view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        view.layoutSubtreeIfNeeded()
        await Task.yield()
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.fittingSize.width.isFinite)
        XCTAssertTrue(view.fittingSize.height.isFinite)
        XCTAssertGreaterThan(view.fittingSize.width, 0, name)
        XCTAssertGreaterThan(view.fittingSize.height, 0, name)
        XCTAssertLessThanOrEqual(view.fittingSize.width, width + 1, "Horizontal overflow: \(name)")
        XCTAssertLessThanOrEqual(view.fittingSize.height, height + 1, "Vertical overflow: \(name)")
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var minimumBrightness: CGFloat = 1
        var maximumBrightness: CGFloat = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: max(1, bitmap.pixelsHigh / 32)) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: max(1, bitmap.pixelsWide / 32)) {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let brightness = (color.redComponent + color.greenComponent + color.blueComponent) / 3
                minimumBrightness = min(minimumBrightness, brightness)
                maximumBrightness = max(maximumBrightness, brightness)
            }
        }
        XCTAssertGreaterThan(maximumBrightness - minimumBrightness, 0.05, "Blank or uniform render: \(name)")
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .deleteOnSuccess
        add(attachment)
    }


}

@MainActor
private final class OpenedMenuCapture: NSObject {
    var menu: NSMenu?

    @objc func didOpen(_ notification: Notification) {
        guard let opened = notification.object as? NSMenu else { return }
        menu = opened
        // SwiftUI populates the native menu when tracking begins.
        opened.perform(#selector(NSMenu.cancelTrackingWithoutAnimation), with: nil, afterDelay: 0,
                       inModes: [.eventTracking, .default, .modalPanel])
    }
}

@MainActor
private final class DateCalendarEscapeProbe {
    var date = Date(timeIntervalSince1970: 1_789_214_400)
    var calendarCloseCount = 0
    var drawerCloseCount = 0
}

private struct DateCalendarEscapeHarness: View {
    let probe: DateCalendarEscapeProbe
    @State private var isPresented = false

    var body: some View {
        EventDrawerScaffold(metrics: .metrics(for: .medium),
                            isCancelShortcutEnabled: !isPresented,
                            onCancel: { probe.drawerCloseCount += 1 }, header: { Text("New event") }) {
            Button("Date") { isPresented = true }
                .popover(isPresented: $isPresented) {
                    EventDateCalendar(selection: Binding(get: { probe.date }, set: { probe.date = $0 }),
                                      range: EventDraftDefaults.supportedDateRange(calendar: .equinoxGregorian()),
                                      calendar: .equinoxGregorian(), today: .today(calendar: .equinoxGregorian()), weekStartWeekday: 1,
                                      metrics: .metrics(for: .medium),
                                      onClose: {
                                          probe.calendarCloseCount += 1
                                          isPresented = false
                                      })
                }
        }
        .task { isPresented = true }
    }
}

@MainActor
private final class AgendaGeometryProbe {
    var frames: [CalendarDate: CGRect] = [:]
}

private struct AgendaGeometryRecorder: NSViewRepresentable {
    let frames: [CalendarDate: CGRect]
    let probe: AgendaGeometryProbe

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        probe.frames = frames
    }
}

@MainActor
private final class DragTrackingWindow: NSWindow {
    var dragEvent: NSEvent?
    override func performDrag(with event: NSEvent) { dragEvent = event }
}

@MainActor
private final class WindowGeometryProbe {
    var maximumWidthMismatch: CGFloat = 0
}
