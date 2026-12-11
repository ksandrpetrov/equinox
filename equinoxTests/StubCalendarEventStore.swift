import XCTest
@testable import EquinoxKit

@MainActor
final class StubCalendarEventStore: CalendarEventStore {
    var operations: [String] = []
    var refetchedRanges: [(first: CalendarDate, last: CalendarDate)] = []
    var readSnapshot: @MainActor () async -> CalendarStoreSnapshot = { snapshot(status: .authorized) }
    var createError: CalendarStoreError?
    var deleteError: CalendarStoreError?
    var createdDrafts: [NewEventDraft] = []
    var onCreate: (@MainActor (NewEventDraft) async throws -> Void)?
    var onDelete: (@MainActor (EventDeletionTarget) async throws -> Void)?
    var onFetch: (@MainActor (CalendarDate, CalendarDate, Bool) async -> Bool)?
    var deletedOccurrences: [EventDeletionTarget] = []
    var accessRequestCount = 0
    var accessGranted = true
    var fetchResult = true
    var refetchResult = true
    var fetchedRanges: [(first: CalendarDate, last: CalendarDate)] = []
    var snapshotCount = 0
    var timeInvalidationCount = 0
    var onTimeInvalidation: () -> Void = {}
    var onSelectionChange: (String, Bool) -> Void = { _, _ in }
    var externalChangeHandler: (@Sendable () -> Void)?

    static func snapshot(
        status: CalendarAccessStatus,
        events: [CalendarDate: [DayEvent]] = [:],
        calendarEntries: [CalendarListEntry] = [],
        hasSelectedCalendars: Bool = true,
        hasCompletedInitialLoad: Bool = true,
        lastFetchError: String? = nil,
        fetchedDayJulians: IndexSet = []
    ) -> CalendarStoreSnapshot {
        CalendarStoreSnapshot(
            accessStatus: status, eventsByDate: status.isAuthorized ? events : [:],
            calendarEntries: status.isAuthorized ? calendarEntries : [],
            defaultCalendarIdentifier: status.isAuthorized ? "work" : nil,
            hasSelectedCalendars: status.isAuthorized && hasSelectedCalendars, lastFetchError: lastFetchError.map(CalendarErrorMessage.reported),
            hasCompletedInitialLoad: status.isAuthorized && hasCompletedInitialLoad,
            fetchedDayJulians: status.isAuthorized ? fetchedDayJulians : []
        )
    }
    func snapshot() async -> CalendarStoreSnapshot {
        snapshotCount += 1
        return await readSnapshot()
    }
    func setExternalChangeHandler(_ handler: @escaping @Sendable () -> Void) async { externalChangeHandler = handler }
    func requestCalendarAccessIfNeeded() async -> Bool {
        accessRequestCount += 1
        return accessGranted
    }
    func fetchEvents(first: CalendarDate, last: CalendarDate, refetch: Bool) async -> Bool {
        if refetch {
            operations.append("refetch")
            refetchedRanges.append((first, last))
        } else {
            fetchedRanges.append((first, last))
        }
        if let onFetch { return await onFetch(first, last, refetch) }
        return refetch ? refetchResult : fetchResult
    }
    func invalidateTimeContext() async {
        timeInvalidationCount += 1
        onTimeInvalidation()
    }
    func createEvent(from draft: NewEventDraft) async throws {
        operations.append("create")
        createdDrafts.append(draft)
        try await onCreate?(draft)
        if let createError { throw createError }
    }
    func deleteEvent(_ target: EventDeletionTarget) async throws {
        operations.append("delete")
        deletedOccurrences.append(target)
        try await onDelete?(target)
        if let deleteError { throw deleteError }
    }
    func updateSelectedCalendar(identifier: String, selected: Bool) async {
        operations.append("select")
        onSelectionChange(identifier, selected)
    }
    func resetCalendarSelection() async { operations.append("reset") }
}
