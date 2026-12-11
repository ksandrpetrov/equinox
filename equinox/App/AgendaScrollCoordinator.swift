import Foundation

@MainActor
protocol AgendaScrollContext: AnyObject {
    var todayDate: CalendarDate { get }
    var selectedDate: CalendarDate { get }
    var agendaScrollToken: Int { get }
    var agendaFocusesDayStart: Bool { get }
    func events(for date: CalendarDate) -> [DayEvent]
    func syncSelectionFromAgendaScroll(_ date: CalendarDate)
    func updateAgendaVisibleRange(first: CalendarDate, last: CalendarDate)
}

extension EventsCoordinator: AgendaScrollContext {}

enum AgendaScrollTarget: Hashable {
    case day(julian: Int)
    case event(id: String, julian: Int)
    case boundary(julian: Int)
}

@Observable
@MainActor
final class AgendaScrollCoordinator {
    var scrolledTarget: AgendaScrollTarget?
    private(set) var requestedTarget: AgendaScrollTarget?
    private(set) var rangeFirst: CalendarDate?
    private(set) var rangeLast: CalendarDate?

    private var userScrollToken: Int?
    private var userScrollHasSettled = false
    private var topVisibleDate: CalendarDate?
    private var programmaticScrollGeneration = 0
    private var pendingFocus: Task<Void, Never>?
    private let now: () -> Date
    private let navigationDelay: @MainActor () async throws -> Void

    init(
        now: @escaping () -> Date = Date.init,
        navigationDelay: @escaping @MainActor () async throws -> Void = {
            try await Task.sleep(for: AgendaFocus.navigationCoalescingDelay)
        }
    ) {
        self.now = now
        self.navigationDelay = navigationDelay
    }

    func displayRange(anchor: CalendarDate) -> (first: CalendarDate, last: CalendarDate) {
        if let rangeFirst, let rangeLast {
            return (rangeFirst, rangeLast)
        }
        return AgendaDisplayRange.initialRange(anchor: anchor)
    }

    func bootstrapRangeIfNeeded(anchor: CalendarDate) {
        if rangeFirst != nil, rangeLast != nil { return }
        let range = AgendaDisplayRange.initialRange(anchor: anchor)
        applyRange(first: range.first, last: range.last)
    }

    func ensureDateInRange(_ date: CalendarDate, anchor: CalendarDate) {
        let current = displayRange(anchor: anchor)
        let expanded = AgendaDisplayRange.rangeCovering(
            date: date,
            first: current.first,
            last: current.last
        )
        if expanded.first != current.first || expanded.last != current.last {
            applyRange(first: expanded.first, last: expanded.last)
        }
    }

    func commitAgendaToCoordinator(_ events: AgendaScrollContext, anchor: CalendarDate) {
        let range = displayRange(anchor: anchor)
        events.updateAgendaVisibleRange(first: range.first, last: range.last)
    }

    @discardableResult
    func extendRangeIfNeeded(for visibleDate: CalendarDate, anchor: CalendarDate) -> Bool {
        let current = displayRange(anchor: anchor)
        guard current.first <= visibleDate, visibleDate <= current.last else { return false }
        var first = current.first
        var last = current.last
        var changed = false

        if AgendaDisplayRange.shouldExtendPast(visible: visibleDate, rangeFirst: first) {
            let extended = AgendaDisplayRange.extendedPast(from: first)
            if extended != first {
                first = extended
                changed = true
            }
        }
        if AgendaDisplayRange.shouldExtendFuture(visible: visibleDate, rangeLast: last) {
            let extended = AgendaDisplayRange.extendedFuture(from: last)
            if extended != last {
                last = extended
                changed = true
            }
        }

        if changed {
            applyRange(first: first, last: last)
        }
        return changed
    }

    func scheduleScrollToFocus(events: AgendaScrollContext) {
        pendingFocus?.cancel()
        let delay = navigationDelay
        pendingFocus = Task { [weak self] in
            do {
                try await delay()
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.scrollToFocus(events: events)
        }
    }

    func scrollToFocus(events: AgendaScrollContext) {
        pendingFocus?.cancel()
        pendingFocus = nil
        let anchor = events.todayDate
        let selected = events.selectedDate
        bootstrapRangeIfNeeded(anchor: anchor)
        ensureDateInRange(selected, anchor: anchor)
        // Grid navigation may have no scroll callback. Load the same margin using the bounded navigation range.
        let margin = AgendaDisplayRange.extendThresholdDays
        ensureDateInRange(max(.minimumSupported, selected.addingDays(-margin)), anchor: anchor)
        ensureDateInRange(min(.maximumSupported, selected.addingDays(margin)), anchor: anchor)
        commitAgendaToCoordinator(events, anchor: anchor)
        userScrollToken = nil
        programmaticScrollGeneration &+= 1
        let target = focusTarget(events: events)
        requestedTarget = target
        scrollAgenda(to: target)
    }

    func beginUserScroll(events: AgendaScrollContext) {
        userScrollHasSettled = false
        pendingFocus?.cancel()
        pendingFocus = nil
        if userScrollToken != events.agendaScrollToken {
            programmaticScrollGeneration &+= 1
            userScrollToken = events.agendaScrollToken
        }
        // Cancel a pending fetch-driven refocus even if the first visible day
        // still matches the selection when the user starts scrolling.
        events.syncSelectionFromAgendaScroll(events.selectedDate)
        synchronizeVisibleDate(events: events)
    }

    func updateVisibleDate(_ date: CalendarDate?, events: AgendaScrollContext) {
        let range = displayRange(anchor: events.todayDate)
        if let date, date < range.first || date > range.last { return }
        topVisibleDate = date
        synchronizeVisibleDate(events: events)
    }

    private func synchronizeVisibleDate(events: AgendaScrollContext) {
        guard userScrollToken == events.agendaScrollToken,
              let date = topVisibleDate, date.isValid else { return }
        if events.selectedDate != date {
            events.syncSelectionFromAgendaScroll(date)
        }
        extendRangeFromScroll(for: date, anchor: events.todayDate, events: events)
    }

    func handleAgendaScroll(to target: AgendaScrollTarget?, anchor: CalendarDate, events: AgendaScrollContext) {
        guard let target, let visibleDate = visibleDate(for: target, events: events) else { return }
        extendRangeFromScroll(for: visibleDate, anchor: anchor, events: events)
    }

    func commitScrollSettle(events: AgendaScrollContext) {
        defer { userScrollHasSettled = userScrollToken == events.agendaScrollToken }
        if case .boundary(let julian) = scrolledTarget {
            extendRangeIfNeeded(for: CalendarDate(julian: julian), anchor: events.todayDate)
            commitAgendaToCoordinator(events, anchor: events.todayDate)
            return
        }
        guard userScrollToken == events.agendaScrollToken else { return }
        synchronizeVisibleDate(events: events)
        commitAgendaToCoordinator(events, anchor: events.todayDate)
    }

    private func extendRangeFromScroll(for date: CalendarDate, anchor: CalendarDate, events: AgendaScrollContext) {
        // SwiftUI can deliver the final header or scroll target after the idle phase.
        // Publish a late extension immediately; there may be no further gesture.
        if extendRangeIfNeeded(for: date, anchor: anchor),
           userScrollHasSettled, userScrollToken == events.agendaScrollToken {
            commitAgendaToCoordinator(events, anchor: anchor)
        }
    }

    private func focusTarget(events: AgendaScrollContext) -> AgendaScrollTarget {
        let selected = events.selectedDate
        let today = events.todayDate
        if !events.agendaFocusesDayStart, selected == today,
           let eventID = AgendaFocus.focusEventID(in: events.events(for: today), now: now()) {
            return .event(id: eventID, julian: today.julian)
        }
        return .day(julian: selected.julian)
    }

    private func visibleDate(for target: AgendaScrollTarget, events: AgendaScrollContext) -> CalendarDate? {
        switch target {
        case .day(let julian), .boundary(let julian):
            return CalendarDate(julian: julian)
        case .event(let id, let julian):
            let date = CalendarDate(julian: julian)
            return events.events(for: date).contains { $0.id == id } ? date : nil
        }
    }

    private func applyRange(first: CalendarDate, last: CalendarDate) {
        rangeFirst = first
        rangeLast = last
        if let visible = topVisibleDate, visible < first || visible > last { topVisibleDate = nil }
    }

    private func scrollAgenda(to target: AgendaScrollTarget) {
        guard scrolledTarget == target else {
            scrolledTarget = target
            return
        }
        scrolledTarget = nil
        let generation = programmaticScrollGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.programmaticScrollGeneration == generation else { return }
            self.scrolledTarget = target
        }
    }
}
