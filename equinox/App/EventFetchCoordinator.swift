import Foundation

@MainActor
final class EventFetchCoordinator {
    private struct PendingFetch {
        var first: CalendarDate
        var last: CalendarDate
        var refetch: Bool
        var preparesCalendarAccess: Bool
        var completions: [CheckedContinuation<Bool, Never>] = []

        mutating func merge(
            range: (first: CalendarDate, last: CalendarDate),
            refetch: Bool,
            preparesCalendarAccess: Bool,
            completion: CheckedContinuation<Bool, Never>?
        ) {
            let merged = EventFetchRange.coalesced(
                current: (first: first, last: last),
                incoming: range
            )
            if merged.first > first || merged.last < last {
                // A distant navigation superseded these ranges; they were not fetched.
                completions.forEach { $0.resume(returning: false) }
                completions.removeAll()
            }
            first = merged.first
            last = merged.last
            self.refetch = self.refetch || refetch
            self.preparesCalendarAccess = self.preparesCalendarAccess || preparesCalendarAccess
            if let completion {
                completions.append(completion)
            }
        }
    }

    private let calendarStore: any CalendarEventStore
    private let loadingIndicator = LoadingIndicatorController()

    private var pendingFetch: PendingFetch?
    private var isDrainingQueue = false
    private var hasPreparedCalendarAccess = false
    private var pendingNavigation: Task<Void, Never>?
    private var pendingStoreChange: Task<Void, Never>?
    private let coalescingDelay: @MainActor () async throws -> Void

    var onPresentationUpdate: ((_ shouldShowLoadingIndicator: Bool, _ isFetchingEvents: Bool) -> Void)?
    var onSyncComplete: ((_ successfulFetch: Bool) async -> Void)?

    init(
        calendarStore: any CalendarEventStore,
        navigationDelay: @escaping @MainActor () async throws -> Void = {
            try await Task.sleep(for: AgendaFocus.navigationCoalescingDelay)
        }
    ) {
        self.calendarStore = calendarStore
        self.coalescingDelay = navigationDelay
        loadingIndicator.onUpdate = { [weak self] shouldShow, isFetching in
            self?.onPresentationUpdate?(shouldShow, isFetching)
        }
    }

    func scheduleNavigationFetch(range: (first: CalendarDate, last: CalendarDate)) {
        guard range.first.isValid, range.last.isValid, range.first <= range.last else { return }
        pendingNavigation?.cancel()
        let delay = coalescingDelay
        pendingNavigation = Task { [weak self] in
            do {
                try await delay()
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.scheduleFetch(range: range)
        }
    }

    /// EventKit has already invalidated the cache. Read the current screen after a
    /// short window measured from the first notice, even if notices keep arriving.
    func scheduleStoreChangeRefresh(_ refresh: @escaping @MainActor () -> Void) {
        guard pendingStoreChange == nil else { return }
        let delay = coalescingDelay
        pendingStoreChange = Task { [weak self] in
            try? await delay()
            guard let self, !Task.isCancelled else { return }
            self.pendingStoreChange = nil
            refresh()
        }
    }

    func scheduleFetch(
        range: (first: CalendarDate, last: CalendarDate),
        refetch: Bool = false,
        preparesCalendarAccess: Bool = false
    ) {
        enqueue(
            range: range,
            refetch: refetch,
            preparesCalendarAccess: preparesCalendarAccess,
            completion: nil
        )
    }

    func fetch(
        range: (first: CalendarDate, last: CalendarDate),
        refetch: Bool = false,
        preparesCalendarAccess: Bool = false
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            enqueue(
                range: range,
                refetch: refetch,
                preparesCalendarAccess: preparesCalendarAccess,
                completion: continuation
            )
        }
    }

    private func enqueue(
        range: (first: CalendarDate, last: CalendarDate),
        refetch: Bool,
        preparesCalendarAccess: Bool,
        completion: CheckedContinuation<Bool, Never>?
    ) {
        guard range.first.isValid, range.last.isValid, range.first <= range.last else {
            completion?.resume(returning: false)
            return
        }
        pendingNavigation?.cancel()
        pendingNavigation = nil
        if refetch {
            pendingStoreChange?.cancel()
            pendingStoreChange = nil
        }

        if pendingFetch != nil {
            pendingFetch?.merge(
                range: range,
                refetch: refetch,
                preparesCalendarAccess: preparesCalendarAccess,
                completion: completion
            )
        } else {
            pendingFetch = PendingFetch(
                first: range.first,
                last: range.last,
                refetch: refetch,
                preparesCalendarAccess: preparesCalendarAccess,
                completions: completion.map { [$0] } ?? []
            )
        }

        guard !isDrainingQueue else { return }
        isDrainingQueue = true
        Task {
            await drainQueue()
        }
    }

    private func drainQueue() async {
        loadingIndicator.beginFetch()
        defer {
            loadingIndicator.endFetch()
            isDrainingQueue = false
        }

        while let request = takePendingFetch() {
            let shouldPrepareAccess = request.preparesCalendarAccess || !hasPreparedCalendarAccess
            let hasAccess: Bool
            if shouldPrepareAccess {
                hasAccess = await calendarStore.requestCalendarAccessIfNeeded()
                hasPreparedCalendarAccess = true
            } else {
                hasAccess = true
            }

            let successfulFetch: Bool
            if !hasAccess {
                successfulFetch = false
            } else {
                successfulFetch = await calendarStore.fetchEvents(
                    first: request.first, last: request.last, refetch: request.refetch
                )
            }

            await onSyncComplete?(successfulFetch)
            request.completions.forEach { $0.resume(returning: successfulFetch) }
        }
    }

    private func takePendingFetch() -> PendingFetch? {
        defer { pendingFetch = nil }
        return pendingFetch
    }
}
