import XCTest
@testable import EquinoxKit

final class AgendaSectionsTests: XCTestCase {
    func testDenseEventMappingRetainsEveryOccurrenceAndEvictsOldDays() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let day = CalendarDate(year: 2026, monthIndex: 9, day: 2)
        let start = day.date(in: calendar)
        let web = try XCTUnwrap(URL(string: "https://zoom.us/j/123456789"))
        for count in [100, 1_000, 10_000] {
            let sources = (0..<count).reversed().map { index in
                makeSource(identifier: "event-\(index)", title: "Встреча 📅 \(index)",
                           startDate: start.addingTimeInterval(Double(index % 240) * 300),
                           endDate: start.addingTimeInterval(Double(index % 240) * 300 + 3600),
                           location: index.isMultiple(of: 2) ? web.absoluteString : nil)
            }
            let outside = makeSource(identifier: "outside", title: "Outside", startDate: start.addingTimeInterval(-86400),
                                     endDate: start.addingTimeInterval(-3600), location: "https://zoom.us/j/999")
            let counter = JoinResolutionCounter()
            let clock = ContinuousClock()
            let began = clock.now
            let mapped = await DayEventBuilder.buildDayEvents(
                from: sources + [outside], rangeStart: start, rangeEnd: start.addingTimeInterval(86400), calendar: calendar,
                resolveNativeJoinURL: { url in await counter.resolve(url) }
            )
            let elapsed = began.duration(to: clock.now)
            XCTAssertEqual(mapped.count, 1)
            let events = try XCTUnwrap(mapped[start])
            XCTAssertEqual(events.count, count)
            XCTAssertEqual(Set(events.map(\.id)).count, count)
            XCTAssertEqual(Set(events.compactMap(\.eventIdentifier)), Set(sources.compactMap { $0.fields.eventIdentifier }))
            XCTAssertTrue(zip(events, events.dropFirst()).allSatisfy {
                $0.slotStartDate <= $1.slotStartDate
            }, "Visible slots must remain sorted at load \(count)")
            let resolved = await counter.urls
            XCTAssertEqual(resolved, [web], "Resolve a shared URL once; skip events without links or outside the range")
            let expectedLinkedIDs = Set(sources.filter { $0.fields.location != nil }.compactMap { $0.fields.eventIdentifier })
            XCTAssertEqual(Set(events.filter { $0.joinURL != nil }.compactMap(\.eventIdentifier)), expectedLinkedIDs)
            XCTAssertEqual(Set(events.compactMap(\.joinURL)), [web], "An unavailable native app must preserve the web URL")

            var cache = EventFetchCache()
            let plan = try XCTUnwrap(cache.prepareFetchRange(first: day, last: day, refetch: false))
            XCTAssertTrue(cache.commitFetch(mapped, plan: plan, calendar: calendar))
            XCTAssertTrue(cache.publishFetchedEvents(inside: [(day, day)]))
            XCTAssertEqual(cache.selectedCalendarEvents[day]?.count, count)
            let emptyRange = (day.addingDays(1), day.addingDays(2))
            let emptyPlan = try XCTUnwrap(cache.prepareFetchRange(first: emptyRange.0, last: emptyRange.1, refetch: false))
            XCTAssertTrue(cache.commitFetch([:], plan: emptyPlan, calendar: calendar))
            XCTAssertTrue(cache.publishFetchedEvents(inside: [emptyRange]))
            XCTAssertTrue(cache.eventsForDate.isEmpty)
            XCTAssertTrue(cache.selectedCalendarEvents.isEmpty)
            XCTAssertNotNil(cache.prepareFetchRange(first: day, last: day, refetch: false))
            let evidence = XCTAttachment(string: "Mapped and sorted \(count) synthetic events: \(elapsed)")
            evidence.name = "event-mapping-\(count)"
            evidence.lifetime = .keepAlways
            add(evidence)
        }
    }

    func testTopVisibleDateFollowsPinnedHeaderUntilNextDayReachesTop() {
        let day = CalendarDate(year: 2026, monthIndex: 10, day: 27)
        let next = day.addingDays(1)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: 0, next: 180]), day)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: -12, next: 20]), day)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: -32, next: 0]), next)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: 0, next: 0]), next)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: 0, next: 20]), day)
    }

    func testTopVisibleDateHandlesUnpinnedHeadersAndOverscroll() {
        let day = CalendarDate(year: 2026, monthIndex: 11, day: 31)
        let next = day.addingDays(1)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: -250, next: -40]), next)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: 15, next: 90]), day)
        // Geometry updates can arrive out of date order. Choose by the actual
        // offset; dates break ties only, regardless of Dictionary iteration order.
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: -10, next: -100]), day)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: 90, next: 15]), next)
        XCTAssertEqual(AgendaSections.topVisibleDate(headerOffsets: [day: 15, next: 15]), day)
        XCTAssertNil(AgendaSections.topVisibleDate(headerOffsets: [:]))
        XCTAssertNil(AgendaSections.topVisibleDate(headerOffsets: [day: .nan, next: .infinity]))
    }

    private func makeEvent(on date: CalendarDate, eventIdentifier: String? = "evt", itemIdentifier: String = "ci-1") -> DayEvent {
        DayEvent(
            id: "e-\(date.julian)",
            eventIdentifier: eventIdentifier,
            calendarItemIdentifier: itemIdentifier,
            title: "Event",
            location: nil,
            notes: nil,
            url: nil,
            startDate: date.date(in: .autoupdatingCurrent),
            endDate: date.date(in: .autoupdatingCurrent),
            slotStartDate: date.date(in: .autoupdatingCurrent),
            slotEndDate: date.date(in: .autoupdatingCurrent),
            isEventAllDay: false,
            isSlotAllDay: false,
            joinURL: nil,
            calendarIdentifier: "cal-1",
            calendarTitle: "Work",
            calendarColorRed: 1,
            calendarColorGreen: 0,
            calendarColorBlue: 0,
            calendarColorAlpha: 1,
            isRecurring: false,
            allowsContentModifications: true,
            participationStatus: nil
        )
    }

    func testDeletionRequiresPersistedEventIdentifier() {
        let date = CalendarDate(year: 2026, monthIndex: 5, day: 14)

        XCTAssertTrue(makeEvent(on: date).allowsDeletion)
        XCTAssertFalse(makeEvent(on: date, eventIdentifier: nil).allowsDeletion)
    }

    func testDayEventMappingPreservesRecurrenceFlag() {
        let startDate = Date(timeIntervalSince1970: 1_800_000_000)
        let fields = EventKitEventFields(
            eventIdentifier: "event-1",
            calendarItemIdentifier: "item-1",
            title: "Weekly sync",
            location: nil,
            notes: nil,
            url: nil,
            startDate: startDate,
            endDate: startDate.addingTimeInterval(3_600),
            isAllDay: false,
            calendarIdentifier: "calendar-1",
            calendarTitle: "Work",
            isRecurring: true,
            allowsContentModifications: true,
            participationRawValue: nil
        )

        let event = DayEventMapping.dayEvent(
            from: fields,
            calendarColorComponents: (red: 1, green: 0, blue: 0, alpha: 1),
            slot: EventDaySlot(
                dayStart: startDate,
                segmentStart: startDate,
                startDate: startDate,
                endDate: startDate.addingTimeInterval(3_600),
                displaysAsAllDay: false
            ),
            joinURL: nil
        )

        XCTAssertTrue(event.isRecurring)
        XCTAssertEqual(event.slotStartDate, startDate)
        XCTAssertEqual(event.slotEndDate, startDate.addingTimeInterval(3_600))
    }

    func testDayEventBuilderSortsContinuationsByVisibleSlotStart() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let targetDay = calendar.date(from: DateComponents(year: 2026, month: 6, day: 11))!
        let targetEnd = calendar.date(byAdding: .day, value: 1, to: targetDay)!
        let alphaStart = calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 23))!
        let betaStart = calendar.date(from: DateComponents(year: 2026, month: 6, day: 9, hour: 22))!

        let eventsByDate = await DayEventBuilder.buildDayEvents(
            from: [
                makeSource(
                    identifier: "beta",
                    title: "Beta",
                    startDate: betaStart,
                    endDate: calendar.date(byAdding: .hour, value: 10, to: targetDay)!
                ),
                makeSource(
                    identifier: "alpha",
                    title: "Alpha",
                    startDate: alphaStart,
                    endDate: calendar.date(byAdding: .hour, value: 9, to: targetDay)!
                )
            ],
            rangeStart: targetDay,
            rangeEnd: targetEnd,
            calendar: calendar,
            resolveNativeJoinURL: { _ in nil }
        )

        let events = try XCTUnwrap(eventsByDate[targetDay])
        XCTAssertEqual(events.map(\.title), ["Alpha", "Beta"])
        XCTAssertEqual(events.map(\.slotStartDate), [targetDay, targetDay])
        XCTAssertEqual(events.map(\.displaysAsAllDay), [false, false])
    }

    func testDetachedOccurrenceIsStillClassifiedAsRecurring() {
        XCTAssertTrue(
            EventKitEventFields.isRecurring(
                hasRecurrenceRules: false,
                isDetached: true
            )
        )
        XCTAssertFalse(
            EventKitEventFields.isRecurring(
                hasRecurrenceRules: false,
                isDetached: false
            )
        )
    }

    func testDeleteConfirmationTitleMatchesEventRecurrence() {
        XCTAssertEqual(
            EventDeletionConfirmation.title(isRecurring: false),
            String(localized: "Delete event?", bundle: .equinox, comment: "Delete event confirmation title")
        )
        XCTAssertEqual(
            EventDeletionConfirmation.title(isRecurring: true),
            String(
                localized: "Delete this occurrence?",
                bundle: .equinox, comment: "Recurring event occurrence deletion confirmation title"
            )
        )
    }

    func testFinalRecurrenceDayRequiresADatedEndOnTheSelectedDay() {
        let calendar = Calendar.equinoxGregorian(timeZone: TimeZone(secondsFromGMT: 0)!)
        let first = CalendarDate(year: 2026, monthIndex: 9, day: 5).date(in: calendar)
        let last = CalendarDate(year: 2026, monthIndex: 9, day: 7).date(in: calendar)
        let end = last.addingTimeInterval(86400 - 1)
        XCTAssertFalse(isFinalRecurrenceDay(occurrenceDate: first, ruleEndDate: end, isDetached: false, calendar: calendar))
        XCTAssertFalse(isFinalRecurrenceDay(occurrenceDate: first.addingTimeInterval(86400), ruleEndDate: end, isDetached: false, calendar: calendar))
        XCTAssertTrue(isFinalRecurrenceDay(occurrenceDate: last, ruleEndDate: end, isDetached: false, calendar: calendar))
        for invalidEnd: Date? in [nil, end.addingTimeInterval(86400), last.addingTimeInterval(-1),
                                  Date(timeIntervalSinceReferenceDate: .infinity)] {
            XCTAssertFalse(isFinalRecurrenceDay(occurrenceDate: last, ruleEndDate: invalidEnd, isDetached: false, calendar: calendar))
        }
        XCTAssertFalse(isFinalRecurrenceDay(occurrenceDate: last, ruleEndDate: end, isDetached: true, calendar: calendar))
        XCTAssertFalse(isFinalRecurrenceDay(occurrenceDate: Date(timeIntervalSinceReferenceDate: .nan), ruleEndDate: end, isDetached: false, calendar: calendar))
    }

    func testFinalRecurrenceDayUsesTheEventsTimeZoneAcrossDST() {
        for zone in ["Europe/Moscow", "America/Los_Angeles"] {
            let calendar = Calendar.equinoxGregorian(timeZone: TimeZone(identifier: zone)!)
            let start = CalendarDate(year: 2026, monthIndex: 10, day: 1).date(in: calendar)
            let nextDay = calendar.date(byAdding: .day, value: 1, to: start)!
            let end = nextDay.addingTimeInterval(-1)
            XCTAssertTrue(isFinalRecurrenceDay(occurrenceDate: start, ruleEndDate: end, isDetached: false, calendar: calendar))
            XCTAssertFalse(isFinalRecurrenceDay(occurrenceDate: start, ruleEndDate: nextDay, isDetached: false, calendar: calendar))
        }
    }

    func testShortTeamsMeetingKeepsWebJoinActionThroughEventMapping() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: TimeZone(secondsFromGMT: 0)!)
        let date = CalendarDate(year: 2026, monthIndex: 8, day: 12).date(in: calendar)
        let url = try XCTUnwrap(URL(string: "https://teams.microsoft.com/meet/1234567890123?p=a%2Bb%2F%3D"))
        let source = makeSource(
            identifier: "teams", title: "Teams meeting", startDate: date,
            endDate: date.addingTimeInterval(3600), location: url.absoluteString
        )
        let events = await DayEventBuilder.buildDayEvents(
            from: [source], rangeStart: date, rangeEnd: date.addingTimeInterval(86400), calendar: calendar,
            resolveNativeJoinURL: { url in
                await NativeJoinURLResolver.resolveNativeJoinURL(from: url, isAppInstalled: { _ in
                    XCTFail("Short Teams URLs must use the original web link without querying installed apps")
                    return true
                })
            }
        )
        XCTAssertEqual(events[date]?.count, 1)
        XCTAssertEqual(events[date]?.first?.joinURL, url)
    }

    private func makeSource(
        identifier: String,
        title: String,
        startDate: Date,
        endDate: Date,
        location: String? = nil
    ) -> DayEventSource {
        DayEventSource(
            fields: EventKitEventFields(
                eventIdentifier: identifier,
                calendarItemIdentifier: identifier,
                title: title,
                location: location,
                notes: nil,
                url: nil,
                startDate: startDate,
                endDate: endDate,
                isAllDay: false,
                calendarIdentifier: "calendar-1",
                calendarTitle: "Work",
                isRecurring: false,
                allowsContentModifications: true,
                participationRawValue: nil
            ),
            calendarColorRed: 1,
            calendarColorGreen: 0,
            calendarColorBlue: 0,
            calendarColorAlpha: 1
        )
    }

    func testOccurrenceIdentityUsesEventIDAndStableFallback() {
        let date = CalendarDate(year: 2026, monthIndex: 5, day: 14)
        XCTAssertTrue(
            makeEvent(on: date, eventIdentifier: "event-a")
                .representsSameOccurrence(as: makeEvent(on: date, eventIdentifier: "event-a"))
        )
        XCTAssertFalse(
            makeEvent(on: date, eventIdentifier: "event-a")
                .representsSameOccurrence(as: makeEvent(on: date, eventIdentifier: "event-b"))
        )
        XCTAssertTrue(
            makeEvent(on: date, eventIdentifier: "event-a")
                .representsSameOccurrence(as: makeEvent(on: date.addingDays(1), eventIdentifier: "event-a"))
        )
        XCTAssertTrue(
            makeEvent(on: date, eventIdentifier: nil)
                .representsSameOccurrence(as: makeEvent(on: date, eventIdentifier: nil))
        )
        XCTAssertTrue(
            makeEvent(on: date, eventIdentifier: nil)
                .representsSameOccurrence(as: makeEvent(on: date.addingDays(1), eventIdentifier: nil))
        )
        XCTAssertFalse(
            makeEvent(on: date, eventIdentifier: nil)
                .representsSameOccurrence(as: makeEvent(on: date, eventIdentifier: nil, itemIdentifier: "ci-2"))
        )
        XCTAssertFalse(
            makeEvent(on: date, eventIdentifier: nil, itemIdentifier: "")
                .representsSameOccurrence(as: makeEvent(on: date, eventIdentifier: nil, itemIdentifier: ""))
        )
    }

    func testIncludesOnlyDaysWithEventsWhenEmptyDaysDisabled() {
        let start = CalendarDate(year: 2026, monthIndex: 5, day: 14)
        let day2 = start.addingDays(1)
        let sections = AgendaSections.sections(
            from: start,
            through: start.addingDays(2),
            pinnedDate: nil,
            showEmptyDays: false,
            eventsFor: { date in
                date == day2 ? [makeEvent(on: date)] : []
            }
        )
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections.first?.0, day2)
    }

    func testIncludesEmptyDaysWhenEnabled() {
        let start = CalendarDate(year: 2026, monthIndex: 5, day: 14)
        let sections = AgendaSections.sections(
            from: start,
            through: start.addingDays(1),
            pinnedDate: nil,
            showEmptyDays: true,
            eventsFor: { _ in [] }
        )
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections.map(\.0), [start, start.addingDays(1)])
    }

    func testRangeIncludesPinnedDateWhenEmptyDaysDisabled() {
        let first = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let selected = first.addingDays(2)
        let last = first.addingDays(4)
        let sections = AgendaSections.sections(
            from: first,
            through: last,
            pinnedDate: selected,
            showEmptyDays: false,
            eventsFor: { _ in [] }
        )
        XCTAssertEqual(sections.map(\.0), [selected])
    }

    func testRangeCoversPastAndFutureDays() {
        let selected = CalendarDate(year: 2026, monthIndex: 5, day: 14)
        let sections = AgendaSections.sections(
            from: selected.addingDays(-2),
            through: selected.addingDays(2),
            pinnedDate: selected,
            showEmptyDays: true,
            eventsFor: { _ in [] }
        )
        XCTAssertEqual(sections.count, 5)
        XCTAssertEqual(sections.map(\.0).first, selected.addingDays(-2))
        XCTAssertEqual(sections.map(\.0).last, selected.addingDays(2))
    }
}

private actor JoinResolutionCounter {
    private(set) var urls: [URL] = []
    func resolve(_ url: URL) -> URL? {
        urls.append(url)
        return nil
    }
}
