import XCTest
@testable import EquinoxKit

final class PanelStateOverlayContentTests: XCTestCase {
    @MainActor
    func testRetryStaysAboveGridUnlessAnEmptyAgendaCanPresentIt() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let failure = "Calendar not found"
        state.events.lastFetchError = failure
        state.preferences.showsAgenda = true
        state.preferences.showDaysWithNoEvents = false
        XCTAssertEqual(AgendaContentState.inlineFetchError(for: state), failure)
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .none)

        func checkBanner() {
            XCTAssertNil(AgendaContentState.inlineFetchError(for: state))
            XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .fetchError(failure))
        }
        state.layout.panelAgendaMaxHeight = 0
        checkBanner()
        state.layout.panelAgendaMaxHeight = AgendaLayout.minHeight
        state.preferences.showsAgenda = false
        checkBanner()
        state.preferences.showsAgenda = true
        state.preferences.showDaysWithNoEvents = true
        checkBanner()
        state.preferences.showDaysWithNoEvents = false
        state.events.hasCompletedInitialEventLoad = false
        checkBanner()
        state.events.hasCompletedInitialEventLoad = true
        state.events.eventsByDate = [state.events.todayDate: [context.event(start: context.now)]]
        checkBanner()
    }

    @MainActor
    func testSaveConfirmationTemporarilyReplacesOnlyRedundantGuidance() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.preferences.hasSeenShortcutTip = false
        state.events.calendarEntries = CalendarTestContext.workCalendarEntries
        let saved = PanelFeedback.savedToHiddenCalendar(id: "family", title: "Family", day: state.events.todayDate)
        state.panel.panelFeedback = saved
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .none)
        state.dismissPanelFeedback()
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .shortcutTip)
        XCTAssertFalse(state.preferences.hasSeenShortcutTip)

        state.events.hasSelectedCalendars = false
        state.panel.panelFeedback = saved
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .none)
        state.dismissPanelFeedback()
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .noCalendarsSelected)
        state.panel.panelFeedback = saved
        state.events.lastFetchError = "Refresh failed"
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .fetchError("Refresh failed"))
        state.events.calendarAccessStatus = .denied
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .permission)
    }

    func testAuthorizedInitialLoadDoesNotShowFalseNoCalendarsState() {
        XCTAssertEqual(
            PanelStateOverlayContent.resolve(
                accessStatus: .authorized,
                hasCompletedInitialLoad: false,
                fetchError: nil,
                hasCalendars: false,
                hasSelectedCalendars: false
            ),
            .none
        )
    }

    func testCompletedLoadDistinguishesUnavailableAndUnselectedCalendars() {
        XCTAssertEqual(
            PanelStateOverlayContent.resolve(
                accessStatus: .authorized,
                hasCompletedInitialLoad: true,
                fetchError: nil,
                hasCalendars: false,
                hasSelectedCalendars: false
            ),
            .noCalendarsAvailable
        )
        XCTAssertEqual(
            PanelStateOverlayContent.resolve(
                accessStatus: .authorized,
                hasCompletedInitialLoad: true,
                fetchError: nil,
                hasCalendars: true,
                hasSelectedCalendars: false
            ),
            .noCalendarsSelected
        )
    }

    func testPermissionAndFetchErrorsTakePriority() {
        XCTAssertEqual(
            PanelStateOverlayContent.resolve(
                accessStatus: .denied,
                hasCompletedInitialLoad: true,
                fetchError: "stale error",
                hasCalendars: true,
                hasSelectedCalendars: true
            ),
            .permission
        )
        XCTAssertEqual(
            PanelStateOverlayContent.resolve(
                accessStatus: .authorized,
                hasCompletedInitialLoad: false,
                fetchError: "fetch failed",
                hasCalendars: false,
                hasSelectedCalendars: false
            ),
            .fetchError("fetch failed")
        )
    }
}
