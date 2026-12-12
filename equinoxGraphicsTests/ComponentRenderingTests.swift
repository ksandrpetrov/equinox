import PDFKit
import SwiftUI
import XCTest
@testable import EquinoxKit

final class ComponentRenderingTests: XCTestCase {
    @MainActor
    func testCalendarCellRendersTheNumeralForItsDate() throws {
        let calendar = Calendar.equinoxGregorian(locale: Locale(identifier: "en_US"), timeZone: .gmt)
        for (size, number) in zip(SizePreference.allCases, [1, 15, 31]) {
            let metrics = SizeMetrics.metrics(for: size)
            func cell(dots: [Color]?, count: Int? = nil) -> some View {
                DayCellView(
                    date: CalendarDate(year: 2026, monthIndex: 0, day: number), isToday: false,
                    isSelected: false, isInCurrentMonth: true,
                    eventCount: count ?? dots?.count ?? 0,
                    dotColors: dots, metrics: metrics, calendar: calendar, onSelect: {}, onOpenEvent: { _ in }
                )
                .frame(width: metrics.cellSize, height: metrics.cellSize)
            }
            XCTAssertEqual(try renderedText(in: cell(dots: nil)), String(number))
            for (count, colors) in [(2, [Color.blue]), (3, [.blue]), (3, [.blue, .green])] {
                let text = try renderedText(in: cell(dots: colors, count: count)).filter { !$0.isWhitespace }
                XCTAssertEqual(text, "\(number)\(count)", "The dots alone undercount the events in \(size)")
            }
            XCTAssertEqual(try renderedText(in: cell(dots: [.blue, .green], count: 2)), String(number))
            XCTAssertEqual(try renderedText(in: cell(dots: nil, count: 3)), String(number))

            let empty = try renderedDocument(in: cell(dots: []))
            let busy = try renderedDocument(in: cell(dots: [.blue]))
            let emptyPage = try XCTUnwrap(empty.page(at: 0))
            let busyPage = try XCTUnwrap(busy.page(at: 0))
            XCTAssertEqual(emptyPage.string, String(number))
            XCTAssertEqual(busyPage.string, String(number))
            XCTAssertEqual(emptyPage.characterBounds(at: 0), busyPage.characterBounds(at: 0),
                           "Event markers must not displace the day number at size \(size)")
            let colors: [Color] = [.blue, .green, .orange]
            XCTAssertTrue(try renderedText(in: cell(dots: colors, count: 125)).contains("125"))
            XCTAssertTrue(try renderedText(in: cell(dots: colors, count: 123_456)).contains("99+"))
        }
    }

    @MainActor
    func testGridAlignsWeekAndDayNumbersWhenMarkersAreUnavailableOrLoading() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let metrics = SizeMetrics.metrics(for: .small)
        state.preferences.showWeeks = true
        state.preferences.showMonthBoundaries = false
        state.preferences.weekStartWeekday = 1
        state.selectDate(CalendarDate(year: 2026, monthIndex: 8, day: 12))

        func positions(dots: Bool) throws -> [CGFloat] {
            state.preferences.showEventDots = dots
            let view = NSHostingView(rootView: CalendarGridView(appState: state, metrics: metrics)
                .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
                .background(Color.white).environment(\.colorScheme, .light))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = view
            defer { window.contentView = nil }
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
            let inset = EquinoxDesign.spacingXS
            let dayWidth = (view.bounds.width - 2 * inset - metrics.weekColumnWidth) / 7
            let centers = [inset + metrics.weekColumnWidth / 2, inset + metrics.weekColumnWidth + dayWidth / 2]
            // The final week number and Monday's date are the lowest ink in their columns.
            return try centers.map { center in
                let columns = Int((center - inset) * scale)...Int((center + inset) * scale)
                let bottom = (0..<bitmap.pixelsHigh).reversed().first { row in
                    columns.contains { x in
                        guard let color = bitmap.colorAt(x: x, y: row)?.usingColorSpace(.sRGB) else { return false }
                        return color.alphaComponent > 0.9 && color.redComponent < 0.6
                    }
                }
                return CGFloat(try XCTUnwrap(bottom, "Expected a visible numeral")) / scale
            }
        }

        let cases: [(CalendarAccessStatus, selected: Bool, loaded: Bool, reservesSpace: Bool)] = [
            (.denied, false, false, false), (.authorized, false, true, false),
            (.authorized, false, false, true), (.authorized, true, true, true)
        ]
        for (access, selected, loaded, reservesSpace) in cases {
            context.store.readSnapshot = {
                StubCalendarEventStore.snapshot(status: access, hasSelectedCalendars: selected, hasCompletedInitialLoad: loaded)
            }
            await state.events.syncFromCalendarStore()
            let off = try positions(dots: false)
            let on = try positions(dots: true)
            for (withoutMarkers, withMarkers) in zip(off, on) {
                XCTAssertEqual(withoutMarkers - withMarkers,
                               reservesSpace ? EquinoxDesign.eventMarkerRowHeight / 2 : 0, accuracy: 0.5)
            }
        }
    }

    @MainActor
    func testWeekdayIndicatorFollowsTheDateWithoutMovingTheGrid() throws {
        let day = CalendarDate(year: 2026, monthIndex: 8, day: 29) // Tuesday
        let symbols = EquinoxFormatters.weekdaySymbols()
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            for start in 0..<7 {
                let dates = monthGridDates(monthDate: day, weekStartWeekday: start, numRows: 6)
                func header(_ selection: CalendarDate?) throws -> NSBitmapImageRep {
                    let row = CalendarWeekdayRow(symbols: symbols, weekStartWeekday: start, dates: dates,
                                                highlightedDate: selection, today: day, metrics: metrics)
                        .frame(width: 7 * metrics.cellSize)
                        .background(EquinoxDesign.ColorToken.surfacePrimary)
                    let renderer = ImageRenderer(content: row)
                    renderer.scale = 2
                    return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                }
                let plain = try header(nil)
                for (selection, weekday) in [(day, 2), (day.addingDays(1), 3)] {
                    let marked = try header(selection)
                    XCTAssertEqual(marked.size, plain.size)
                    let expected = columnForWeekday(startDOW: start, dow: weekday)
                    let y = marked.pixelsHigh - 2
                    for column in 0..<7 {
                        let x = Int(metrics.cellSize * CGFloat(2 * column + 1))
                        let active = try XCTUnwrap(marked.colorAt(x: x, y: y))
                        let normal = try XCTUnwrap(plain.colorAt(x: x, y: y))
                        XCTAssertEqual(active != normal, column == expected, "\(size), week starts on \(start), column \(column)")
                    }
                }
            }
        }
    }

    @MainActor
    func testAdjacentMonthLabelsFitAlongsideEventCountsInEveryGridSize() throws {
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            let gridWidth = metrics.panelWidth - 2 * (EquinoxDesign.panelPadding + EquinoxDesign.spacingXS)
            let columnWidth = (gridWidth - metrics.weekColumnWidth) / 7
            for localeID in ["ru_RU", "en_US"] {
                let locale = Locale(identifier: localeID)
                let calendar = Calendar.equinoxGregorian(locale: locale, timeZone: .gmt)
                func label(_ date: CalendarDate, boundaries: Bool = true, current: Bool = false) throws -> String {
                    let cell = DayCellView(
                        date: date, isToday: false, isSelected: false, isInCurrentMonth: current,
                        showMonthBoundaries: boundaries, eventCount: 12, dotColors: [.blue, .green],
                        metrics: metrics, calendar: calendar, onSelect: {}, onOpenEvent: { _ in }
                    )
                    .frame(width: columnWidth, height: metrics.cellSize)
                    return try renderedText(in: cell).filter { !$0.isWhitespace }
                }
                for index in 0..<12 {
                    let first = CalendarDate(year: 2027, monthIndex: index, day: 1)
                    // PDF text extraction may map visually identical glyphs to the same Unicode scalar.
                    let reference = Text(EquinoxFormatters.agendaHeader(first, locale: locale))
                        .font(EquinoxDesign.weekdayHeaderFont(size: metrics.fontSize))
                    let text = try renderedText(in: reference).filter { !$0.isWhitespace }
                    XCTAssertEqual(try label(first), text + "12", "\(size), \(localeID), \(index)")
                }
                let january = CalendarDate(year: 2027, monthIndex: 0, day: 1)
                XCTAssertEqual(try label(january, boundaries: false), "112")
                XCTAssertEqual(try label(january, current: true), "112")
                XCTAssertEqual(try label(january.addingDays(1)), "212")
            }
        }
    }

    @MainActor
    func testEventDotIsVisibleEvenWhenItsColorMatchesThePanel() throws {
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            for scheme in [ColorScheme.light, .dark] {
                let surface = EquinoxDesign.ColorToken.surfacePrimary
                let cell = DayCellView(
                    date: CalendarDate(year: 2026, monthIndex: 8, day: 4), isToday: false, isSelected: false,
                    isInCurrentMonth: true,
                    eventCount: 1, dotColors: [surface], metrics: metrics, calendar: .equinoxGregorian(),
                    onSelect: {}, onOpenEvent: { _ in }
                )
                .frame(width: metrics.cellSize, height: metrics.cellSize)
                .background(surface)
                .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: cell)
                for scale in [1, 2] {
                    renderer.scale = CGFloat(scale)
                    let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                    func brightness(_ x: Int, _ y: Int) throws -> Double {
                        luminance(try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)))
                    }
                    let background = try brightness(0, 0)
                    var visiblePixels = 0
                    // Only the marker is in the bottom third. Don't let the numeral satisfy the check.
                    for y in (bitmap.pixelsHigh * 2 / 3)..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            let ink = try brightness(x, y)
                            if (max(ink, background) + 0.05) / (min(ink, background) + 0.05) >= 3 {
                                visiblePixels += 1
                            }
                        }
                    }
                    XCTAssertGreaterThanOrEqual(visiblePixels, 3 * scale, "\(size), \(scheme), \(scale)x")
                }
            }
        }
    }

    @MainActor
    func testDaySelectionKeepsCalendarColorsAndDistinguishesToday() throws {
        let calendar = Calendar.equinoxGregorian()
        let day = CalendarDate(year: 2026, monthIndex: 8, day: 29)
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            for scheme in [ColorScheme.light, .dark] {
                func image(today: Bool, selected: Bool) throws -> CGImage {
                    let cell = DayCellView(
                        date: day, isToday: today, isSelected: selected, isInCurrentMonth: true,
                        eventCount: 2, dotColors: [.purple, .green], metrics: metrics, calendar: calendar,
                        onSelect: {}, onOpenEvent: { _ in }
                    )
                    .frame(width: metrics.cellSize, height: metrics.cellSize)
                    .background(EquinoxDesign.ColorToken.surfacePrimary)
                    .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: cell)
                    renderer.scale = 2
                    return try XCTUnwrap(renderer.cgImage)
                }
                func pixels(_ image: CGImage, in rect: CGRect) throws -> Data {
                    let crop = try XCTUnwrap(image.cropping(to: rect))
                    return try XCTUnwrap(NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]))
                }
                let ordinary = try image(today: false, selected: false)
                let selected = try image(today: false, selected: true)
                let today = try image(today: true, selected: true)
                let bounds = CGRect(x: 0, y: 0, width: ordinary.width, height: ordinary.height)
                let bands = bounds.divided(atDistance: EquinoxDesign.eventMarkerRowHeight * 2, from: .maxYEdge)
                let markers = try pixels(ordinary, in: bands.slice)
                XCTAssertEqual(try pixels(selected, in: bands.slice), markers)
                XCTAssertEqual(try pixels(today, in: bands.slice), markers)
                XCTAssertNotEqual(try pixels(today, in: bands.remainder), try pixels(selected, in: bands.remainder))
            }
        }
    }

    @MainActor
    func testTodayOutlineHasNoFlatEdgesOutsideTheCircle() throws {
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            // The stroke artifacts only reproduce in a hosted view, not in ImageRenderer.
            let view = NSHostingView(rootView: CalendarDayHighlight(isToday: true, isSelected: false, metrics: metrics)
                .frame(width: metrics.cellSize, height: metrics.cellSize)
                .background(Color.white).environment(\.colorScheme, .light))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.contentView = nil }
            view.layoutSubtreeIfNeeded()
            let pixels = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: pixels)
            let side = pixels.pixelsWide
            // Only the center of the outermost scanline should touch a circular ring.
            for x in [side / 4, side / 2, 3 * side / 4] {
                let color = try XCTUnwrap(pixels.colorAt(x: x, y: 0)?.usingColorSpace(.sRGB))
                XCTAssertEqual(color.blueComponent < 0.8, x == side / 2, "\(size), x = \(x)")
            }
        }
    }

    @MainActor
    func testOpenEventOutlineJoinsTheDaysWithoutFramingTheSelectionTwice() throws {
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            let width = metrics.panelWidth / 7
            let row = HStack(spacing: 0) {
                InspectedEventHighlight(joinsPrevious: false, joinsNext: true, isSelected: true, metrics: metrics)
                    .frame(width: width)
                InspectedEventHighlight(joinsPrevious: true, joinsNext: false, isSelected: false, metrics: metrics)
                    .frame(width: width)
            }
            .frame(height: metrics.cellSize - EquinoxDesign.eventMarkerRowHeight)
            .background(Color.white)
            .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: row)
            renderer.scale = 2
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            let x = image.pixelsWide / 2
            let y = image.pixelsHigh / 2
            let fill = try XCTUnwrap(image.colorAt(x: x + x / 2, y: y))
            let background = try XCTUnwrap(image.colorAt(x: 0, y: y))
            XCTAssertNotEqual(fill, background)
            XCTAssertEqual(image.colorAt(x: x / 4, y: y), background, "Extra outline around the selection in \(size)")
            for column in (x - 1)...(x + 1) {
                XCTAssertEqual(image.colorAt(x: column, y: y), fill, "Vertical seam in \(size)")
                XCTAssertNotEqual(image.colorAt(x: column, y: 0), fill, "Missing outline in \(size)")
            }
        }
    }

    @MainActor
    func testAgendaSelectionMarksTheDateWithoutMovingTheHeading() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let today = CalendarDate(year: 2026, monthIndex: 8, day: 29)
        let now = today.date(in: calendar).addingTimeInterval(13 * 3600)
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            for day in [today, today.addingDays(1)] {
                func heading(selected: Bool) throws -> NSBitmapImageRep {
                    let header = AgendaSectionHeader(date: day, calendar: calendar, now: now, metrics: metrics,
                                                     eventCount: 2, isSelected: selected, showsCurrentTime: day == today)
                        .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
                        .background(EquinoxDesign.ColorToken.surfaceRaised)
                    return NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: header).cgImage))
                }
                let selected = try heading(selected: true)
                let plain = try heading(selected: false)
                XCTAssertEqual(selected.size, plain.size)
                // Sample beyond the date glyphs to distinguish the selection shape from a text color change.
                let x = Int(EquinoxDesign.spacingXS + metrics.agendaTimeColumnWidth + 1)
                let y = plain.pixelsHigh / 2
                XCTAssertNotEqual(selected.colorAt(x: x, y: y), plain.colorAt(x: x, y: y), "\(size) \(day)")
            }
        }
    }

    @MainActor
    func testAgendaHeadingUsesSpareRoomForTheWeekdayAndKeepsTheClockAndCount() throws {
        let calendar = Calendar.equinoxGregorian(locale: EquinoxFormatters.appLocale, timeZone: .gmt)
        let today = CalendarDate(year: 2026, monthIndex: 8, day: 29)
        let now = today.date(in: calendar).addingTimeInterval(13 * 3600)
        let tomorrow = today.addingDays(1)
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            func heading(for day: CalendarDate) throws -> String {
                try renderedText(in: AgendaSectionHeader(date: day, calendar: calendar, now: now, metrics: metrics,
                    eventCount: 12, isSelected: day == today, showsCurrentTime: day == today)
                    .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
            }
            let current = try heading(for: today)
            let upcoming = try heading(for: tomorrow)
            let count = try renderedText(in: Text(verbatim: EquinoxFormatters.eventCount(12)).fixedSize())
            let clock = try renderedText(in: Text(verbatim: EquinoxFormatters.shortTime(now, timeZone: .gmt)).fixedSize())
            XCTAssertTrue(current.contains(clock) && current.contains(count), current)
            XCTAssertTrue(upcoming.contains(count), upcoming)
            if size == .large {
                let weekday = EquinoxFormatters.agendaWeekday(tomorrow, capitalization: .middleOfSentence)
                XCTAssertTrue(upcoming.contains(try renderedText(in: Text(verbatim: weekday).fixedSize())), upcoming)
            }
        }
    }

    @MainActor
    func testAgendaStripesSeparateMatchingColorsFromTheListBackground() throws {
        let surface = EquinoxDesign.ColorToken.surfaceRaised
        let metrics = SizeMetrics.metrics(for: .small)
        for scheme in [ColorScheme.light, .dark] {
            for emphasized in [false, true] {
                let marker = AgendaTimelineMarker(calendarColor: surface, isEmphasized: emphasized,
                                                  width: metrics.agendaTimelineColumnWidth)
                    .frame(height: metrics.agendaRowMinHeight)
                    .background(surface)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: marker)
                for scale in [1, 2] {
                    renderer.scale = CGFloat(scale)
                    let pixels = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                    let scanline = try (0..<pixels.pixelsWide).map { x in
                        luminance(try XCTUnwrap(pixels.colorAt(x: x, y: pixels.pixelsHigh / 2)?.usingColorSpace(.sRGB)))
                    }
                    let background = try XCTUnwrap(scanline.first)
                    let edges = scanline.filter { (max($0, background) + 0.05) / (min($0, background) + 0.05) >= 3 }
                    XCTAssertGreaterThanOrEqual(edges.count, 2, "\(scheme), emphasized=\(emphasized), \(scale)×")
                    XCTAssertEqual(scanline[scanline.count / 2], background, accuracy: 0.01,
                                   "The center must preserve the calendar's own color")
                }
            }
        }
    }

    @MainActor
    func testTenWeekGridSeparatesBothMonthTransitions() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        let metrics = SizeMetrics.metrics(for: .small)
        // March starts on Sunday, April on Wednesday. Both transitions are visible in ten weeks.
        let month = CalendarDate(year: 2026, monthIndex: 1, day: 1)
        prefs.weekStartWeekday = 0
        prefs.showWeeks = false
        let dates = monthGridDates(monthDate: month, weekStartWeekday: prefs.weekStartWeekday, numRows: 10)
        func grid(boundaries: Bool) throws -> NSBitmapImageRep {
            prefs.showMonthBoundaries = boundaries
            let content = CalendarGridContent(prefs: prefs, metrics: metrics, gridDates: dates,
                                              month: month, selectedDate: month, today: month, showsEventDots: prefs.showEventDots) { _, _, _ in
                Color.clear.frame(height: metrics.cellSize)
            }
            .frame(width: metrics.panelWidth)
            .background(EquinoxDesign.ColorToken.surfacePrimary)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        let on = try grid(boundaries: true)
        let off = try grid(boundaries: false)
        XCTAssertEqual(on.size, off.size)
        func dividers(at x: Int) -> [Int] {
            var result: [Int] = []
            var inLine = false
            for y in 0..<on.pixelsHigh {
                let changed = on.colorAt(x: x, y: y) != off.colorAt(x: x, y: y)
                if changed && !inLine { result.append(y) }
                inLine = changed
            }
            return result
        }
        let left = dividers(at: on.pixelsWide / 4)
        let right = dividers(at: on.pixelsWide * 3 / 4)
        XCTAssertEqual(left.count, 2)
        XCTAssertEqual(right.count, 2)
        XCTAssertEqual(left.first, right.first)
        XCTAssertGreaterThan(try XCTUnwrap(left.last), try XCTUnwrap(right.last))
    }

    @MainActor
    func testPickerFollowsCustomWeekdaysAndMonthDividersWithoutMovingDates() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let prefs = state.preferences
        let start = 4 // Thursday
        let day = CalendarDate(year: 2026, monthIndex: 8, day: 29)
        let dates = monthGridDates(monthDate: day, weekStartWeekday: start, numRows: 6)
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            func grid(highlights: Int, boundaries: Bool) throws -> NSBitmapImageRep {
                prefs.highlightedWeekdays = highlights
                prefs.showMonthBoundaries = boundaries
                let grid = CalendarPickerGrid(dates: dates, calendar: state.displayCalendar, weekStartWeekday: start,
                                              highlightedDate: day, today: day, metrics: metrics,
                                              guides: CalendarGridGuides(preferences: prefs, weekStartWeekday: start)) { _ in
                    Color.clear.frame(width: metrics.cellSize, height: metrics.cellSize)
                }
                .background(EquinoxDesign.ColorToken.surfaceRaised)
                let renderer = ImageRenderer(content: grid)
                renderer.scale = 2
                return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            }
            let plain = try grid(highlights: 0, boundaries: false)
            let monday = try grid(highlights: 1 << 1, boundaries: false)
            let divided = try grid(highlights: 0, boundaries: true)
            XCTAssertEqual(plain.size, monday.size)
            XCTAssertEqual(plain.size, divided.size)
            for column in 0..<7 {
                let x = Int(metrics.cellSize) * (2 * column + 1)
                let y = plain.pixelsHigh / 2
                XCTAssertEqual(plain.colorAt(x: x, y: y) != monday.colorAt(x: x, y: y), column == 4)
                XCTAssertTrue((0..<plain.pixelsHigh).contains { plain.colorAt(x: x, y: $0) != divided.colorAt(x: x, y: $0) })
            }
        }
    }

    @MainActor
    func testDateNavigatorFitsTheNextEventAndKeepsAStableHeightOnEmptyDays() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let today = state.events.todayDate
        let tomorrow = today.addingDays(1)
        let first = context.now.addingTimeInterval(10 * 3600 + 25 * 60)
        let title = "Cover artwork for the October issue and print layouts"
        let events = (0..<12).map { offset in
            context.event(start: first.addingTimeInterval(Double(offset * 60)), title: offset == 0 ? title : "Meeting")
        }
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [today: events],
                                            calendarEntries: CalendarTestContext.workCalendarEntries,
                                            fetchedDayJulians: IndexSet(integersIn: today.julian...tomorrow.julian))
        }
        await context.finishInitialization()
        let timing = try XCTUnwrap(EquinoxFormatters.relativeTime(until: first, from: context.now, calendar: state.calendar))
        for size in SizePreference.allCases {
            let width = SizeMetrics.metrics(for: size).cellSize * 7
            let preview = DateNavigatorSchedulePreview(appState: state, day: today).frame(width: width)
            let text = try renderedText(in: preview)
            for label in [title, EquinoxFormatters.shortTime(first, timeZone: state.calendar.timeZone),
                          timing, EquinoxFormatters.eventCount(events.count)] {
                let expected = try renderedText(in: Text(verbatim: label).fixedSize())
                XCTAssertTrue(text.contains(expected), "\(size): \(expected) in \(text)")
            }
            let empty = DateNavigatorSchedulePreview(appState: state, day: tomorrow).frame(width: width)
            XCTAssertEqual(NSHostingView(rootView: preview).fittingSize, NSHostingView(rootView: empty).fittingSize)
        }
    }

    @MainActor
    func testEmptySettingsSearchNamesTheCurrentPaneAtMinimumWidth() throws {
        let size = ProposedViewSize(width: SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth,
                                    height: SettingsDesign.windowMinHeight)
        for tab in SettingsTab.allCases {
            let result = try renderedText(in: SettingsSearchEmptyState(tab: tab), proposal: size)
            let title = try renderedText(in: Text(verbatim: tab.title).fixedSize())
            XCTAssertTrue(result.contains(title), "\(tab): \(result)")
        }
    }

    @MainActor
    func testPanelPreviewUsesTheSelectedPanelWidthInSettings() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        let minimumDetailWidth = SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth
        let available = minimumDetailWidth - 2 * (SettingsDesign.detailPadding + EquinoxDesign.spacingMD)
        for size in SizePreference.allCases {
            prefs.sizePreference = size.rawValue
            let renderer = ImageRenderer(content: AppearancePreview(prefs: prefs))
            renderer.proposedSize = ProposedViewSize(width: available, height: nil)
            let image = try XCTUnwrap(renderer.nsImage)
            XCTAssertEqual(image.size.width, SizeMetrics.metrics(for: size).panelWidth, accuracy: 1, "\(size)")
        }
    }

    @MainActor
    func testAppearancePreviewReflectsWeekStartAndVisibleSections() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        prefs.backgroundStyle = BackgroundStyle.solid.rawValue
        let labels = EquinoxFormatters.weekdaySymbols().map { $0.uppercased() }
        let title = String(localized: "Team standup", bundle: .equinox)
        func preview() throws -> String {
            try renderedText(in: AppearancePreview(prefs: prefs).frame(width: 420).fixedSize(horizontal: false, vertical: true))
        }
        for start in [0, 1, 6] {
            prefs.weekStartWeekday = start
            prefs.showsAgenda = start != 0
            prefs.showWeeks = start == 6
            prefs.showLocation = start == 1
            let text = try preview()
            let ordered = (0..<7).map { labels[(start + $0) % 7] }.joined()
            XCTAssertTrue(text.contains(String(AppearancePreview.sampleDay.year)), text)
            XCTAssertTrue(text.filter { !$0.isWhitespace }.contains(ordered), text)
            XCTAssertEqual(text.contains("#"), prefs.showWeeks, text)
            XCTAssertEqual(text.contains(title), prefs.showsAgenda, text)
            XCTAssertEqual(text.contains("Google Meet"), prefs.showLocation, text)
        }
    }

    @MainActor
    func testAgendaPreviewReflectsHeightLocationAndEmptyDaysWithoutCalendarAccess() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        prefs.backgroundStyle = BackgroundStyle.solid.rawValue
        prefs.showsAgenda = true
        let empty = String(localized: "No events", bundle: .equinox)
        let meeting = String(localized: "Team standup", bundle: .equinox)
        let lunch = String(localized: "Lunch with Anna", bundle: .equinox)
        for size in SizePreference.allCases {
            prefs.sizePreference = size.rawValue
            let width = SizeMetrics.metrics(for: size).panelWidth
            func preview() -> some View {
                AppearancePreview(prefs: prefs, content: .agenda)
                    .frame(width: width).fixedSize(horizontal: false, vertical: true)
            }
            prefs.agendaHeightRatio = AgendaLayout.defaultHeightRatio
            prefs.showLocation = false
            prefs.showDaysWithNoEvents = false
            let compact = NSHostingView(rootView: preview()).fittingSize.height
            let text = try renderedText(in: preview())
            XCTAssertTrue(text.contains(meeting), text)
            XCTAssertTrue(text.contains(lunch), text)
            XCTAssertFalse(text.contains("Google Meet"), text)
            XCTAssertFalse(text.contains(empty), text)

            prefs.showDaysWithNoEvents = true
            let withEmptyDay = try renderedText(in: preview())
            XCTAssertTrue(withEmptyDay.contains(empty), withEmptyDay)
            XCTAssertFalse(withEmptyDay.contains("Google Meet"), withEmptyDay)
            prefs.showLocation = true
            XCTAssertEqual(NSHostingView(rootView: preview()).fittingSize.height, compact, accuracy: 1)
            prefs.agendaHeightRatio = AgendaLayout.maximumHeightRatio
            XCTAssertGreaterThan(NSHostingView(rootView: preview()).fittingSize.height, compact)
            let expanded = try renderedText(in: preview())
            XCTAssertTrue(expanded.contains("Google Meet"), expanded)
            XCTAssertTrue(expanded.contains(empty), expanded)
            XCTAssertTrue(expanded.contains(lunch), expanded)
        }
        XCTAssertEqual(context.store.accessRequestCount, 0)
    }

    @MainActor
    func testCalendarPreviewUsesTheConfiguredNumberOfWeeks() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        let metrics = SizeMetrics.metrics(for: .medium)
        prefs.sizePreference = SizePreference.medium.rawValue
        prefs.showsAgenda = true
        func height(_ content: AppearancePreview.Content) -> CGFloat {
            NSHostingView(rootView: AppearancePreview(prefs: prefs, content: content)
                .frame(width: metrics.panelWidth).fixedSize(horizontal: false, vertical: true)).fittingSize.height
        }
        prefs.calendarRowCount = 6
        let sixWeeks = height(.calendar)
        let panel = height(.panel)
        prefs.calendarRowCount = 10
        XCTAssertEqual(height(.calendar) - sixWeeks, 4 * (metrics.cellSize + EquinoxDesign.spacingXS), accuracy: 1)
        XCTAssertEqual(height(.panel), panel, accuracy: 1)
        prefs.showsAgenda = false
        XCTAssertEqual(height(.calendar) - sixWeeks, 4 * (metrics.cellSize + EquinoxDesign.spacingXS), accuracy: 1)
        XCTAssertLessThan(height(.panel), panel)
    }

    @MainActor
    func testParticipationLabelTextHasReadableContrastInBothThemes() throws {
        for scheme in [ColorScheme.light, .dark] {
            for status in EventParticipationStatus.allCases {
                let label = EventDetailStatusLabel(status: status).padding(8)
                    .background(EquinoxDesign.ColorToken.surfacePrimary)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: label)
                renderer.scale = 2
                let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                func brightness(_ x: Int, _ y: Int) throws -> Double {
                    luminance(try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)))
                }
                let background = try brightness(1, 1)
                var contrast = 1.0
                // Only the text occupies the right half. The symbol must not satisfy the threshold.
                for x in bitmap.pixelsWide / 2..<bitmap.pixelsWide {
                    for y in 0..<bitmap.pixelsHigh {
                        let ink = try brightness(x, y)
                        contrast = max(contrast, (max(ink, background) + 0.05) / (min(ink, background) + 0.05))
                    }
                }
                XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(status), \(scheme)")
            }
        }
    }

    @MainActor
    func testStatusIconReusesOnlyMatchingTemplateAndScale() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        prefs.showMeetingIndicator = false
        prefs.isIconHidden = false
        var renderer = MenuBarIconRenderer()
        let today = context.appState.events.todayDate
        func image(_ day: CalendarDate, due: Bool = false, clock: Bool = false, scale: CGFloat = 2) -> NSImage? {
            renderer.statusImage(prefs: prefs, calendar: context.appState.calendar, today: day,
                                 meetingIsDue: due, clockIsVisible: clock, scale: scale)
        }
        let plain = try XCTUnwrap(image(today))
        XCTAssertIdentical(plain, image(today, due: true, clock: true))
        prefs.showMeetingIndicator = true
        let meeting = try XCTUnwrap(image(today, due: true))
        XCTAssertNotIdentical(plain, meeting)
        XCTAssertIdentical(meeting, image(today, due: true))
        XCTAssertNotIdentical(meeting, image(today, due: true, scale: 1))
        let tomorrow = try XCTUnwrap(image(today.addingDays(1)))
        XCTAssertNotIdentical(tomorrow, image(today))
        prefs.isIconHidden = true
        XCTAssertNil(image(today, clock: true))
        let fallback = try XCTUnwrap(image(today))
        XCTAssertIdentical(fallback, image(today.addingDays(1)))
        XCTAssertNotIdentical(fallback, image(today, due: true))
    }

    @MainActor
    func testWeekdayLabelsHaveReadableContrastOnPanelSurface() throws {
        func sample(_ color: Color, scheme: ColorScheme) throws -> NSColor {
            let renderer = ImageRenderer(content: color.frame(width: 8, height: 8)
                .background(EquinoxDesign.ColorToken.surfacePrimary)
                .environment(\.colorScheme, scheme))
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            return try XCTUnwrap(bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
        }
        for scheme in [ColorScheme.light, .dark] {
            let labels = [EquinoxDesign.ColorToken.textSecondary, EquinoxDesign.ColorToken.actionText,
                          EquinoxDesign.ColorToken.presentText]
            for surface in [EquinoxDesign.ColorToken.surfacePrimary, EquinoxDesign.ColorToken.surfaceRaised] {
                let background = try luminance(sample(surface, scheme: scheme))
                for color in labels {
                    let foreground = try luminance(sample(color, scheme: scheme))
                    let ratio = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "Unreadable \(color) on \(surface) in \(scheme)")
                }
            }
        }
    }

    @MainActor
    func testErrorAndWarningMessagesHaveReadableContrast() throws {
        for scheme in [ColorScheme.light, .dark] {
            let surfaceRenderer = ImageRenderer(content: EquinoxDesign.ColorToken.surfacePrimary
                .frame(width: 8, height: 8).environment(\.colorScheme, scheme))
            let surfaceBitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(surfaceRenderer.cgImage))
            let surface = try XCTUnwrap(surfaceBitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
            for style in [EquinoxBannerStyle.error, .warning] {
                for presentation in [EquinoxBannerPresentation.card, .filled] {
                    let content = EquinoxBanner(message: "Calendar error details", style: style, presentation: presentation)
                        .frame(width: 320)
                        .background(EquinoxDesign.ColorToken.surfacePrimary)
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: content)
                    let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                    let background = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh - 3)?.usingColorSpace(.sRGB))
                    switch presentation {
                    case .filled:
                        XCTAssertGreaterThan(background.redComponent - background.blueComponent, 0.04,
                                             "Filled error/warning backgrounds must carry their warm semantic tint")
                    case .card:
                        XCTAssertLessThan(background.redComponent - background.blueComponent, 0.01,
                                          "A neutral card must not acquire the filled warning tint")
                        let surfaceDifference = abs(background.redComponent - surface.redComponent)
                            + abs(background.greenComponent - surface.greenComponent)
                            + abs(background.blueComponent - surface.blueComponent)
                        XCTAssertGreaterThan(surfaceDifference, 0.03, "The card must remain distinct from its surrounding surface")
                    }
                    let backgroundLuminance = luminance(background)
                    var strongestGlyphContrast = 1.0
                    // Exclude the decorative icon, border and padding. Test the
                    // interior of the rendered text rather than antialiased edges.
                    for y in 8..<(bitmap.pixelsHigh - 8) {
                        for x in 48..<280 {
                            let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            let foreground = luminance(pixel)
                            let ratio = (max(foreground, backgroundLuminance) + 0.05)
                                / (min(foreground, backgroundLuminance) + 0.05)
                            strongestGlyphContrast = max(strongestGlyphContrast, ratio)
                        }
                    }
                    XCTAssertGreaterThanOrEqual(strongestGlyphContrast, 4.5, "\(style), \(presentation), \(scheme)")
                    try exportDesignPreview(content, name: "banner-\(style)-\(presentation)-\(scheme)", width: 320, scheme: scheme)
                }
            }
        }
    }

    @MainActor
    private func luminance(_ color: NSColor) -> Double {
        func linear(_ component: CGFloat) -> Double {
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return linear(color.redComponent) * 0.2126
            + linear(color.greenComponent) * 0.7152
            + linear(color.blueComponent) * 0.0722
    }

    @MainActor
    func testSurfaceColorsAdaptToLightAndDarkAppearance() throws {
        let colors = [
            EquinoxDesign.ColorToken.surfacePrimary,
            EquinoxDesign.ColorToken.surfaceRaised,
        ]
        for color in colors {
            var brightness: [CGFloat] = []
            for scheme in [ColorScheme.light, .dark] {
                let renderer = ImageRenderer(content: color.frame(width: 8, height: 8).environment(\.colorScheme, scheme))
                let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                let sample = try XCTUnwrap(bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
                XCTAssertGreaterThan(sample.alphaComponent, 0.99)
                brightness.append((sample.redComponent + sample.greenComponent + sample.blueComponent) / 3)
            }
            XCTAssertGreaterThan(brightness[0] - brightness[1], 0.2, "Surface must visibly adapt to the appearance")
        }
    }

    @MainActor
    func testNumericMenuBarWidthIsStableAcrossMonth() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        prefs.showMeetingIndicator = true
        for style in MenuBarIconStyle.allCases {
            prefs.menuBarIconType = style.rawValue
            for scale: CGFloat in [1, 2] {
                for meeting in [false, true] {
                    var widths = Set<CGFloat>()
                    var images = Set<Data>()
                    for day in 1...31 {
                        let image = try XCTUnwrap(MenuBarIconRenderer.iconImage(
                            text: String(day), prefs: prefs, shouldShowMeetingIndicator: meeting, scale: scale
                        ))
                        widths.insert(image.size.width)
                        images.insert(try XCTUnwrap(image.tiffRepresentation))
                    }
                    XCTAssertEqual(widths.count, 1, "\(style), \(scale)×, meeting=\(meeting): \(widths)")
                    XCTAssertEqual(images.count, 31, "All days must remain distinguishable in \(style)")
                }
            }
        }
    }

    @MainActor
    func testMenuBarIconsRenderForEveryStyleAndMeetingState() throws {
        let suite = "equinox.graphics.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter())
        prefs.showMeetingIndicator = true
        var plainImages: [Int: NSImage] = [:]
        for style in MenuBarIconStyle.allCases {
            prefs.menuBarIconType = style.rawValue
            prefs.showMeetingIndicator = true
            let plain = try XCTUnwrap(MenuBarIconRenderer.iconImage(text: "12", prefs: prefs, shouldShowMeetingIndicator: false, scale: 2))
            let meeting = try XCTUnwrap(MenuBarIconRenderer.iconImage(text: "12", prefs: prefs, shouldShowMeetingIndicator: true, scale: 2))
            XCTAssertTrue(plain.isTemplate)
            XCTAssertTrue(meeting.isTemplate)
            XCTAssertGreaterThan(plain.size.width, 0)
            XCTAssertGreaterThan(plain.size.height, 0)
            XCTAssertGreaterThan(meeting.size.width, plain.size.width, "The meeting glyph must occupy space: \(style)")
            XCTAssertNotEqual(meeting.tiffRepresentation, plain.tiffRepresentation)
            for scale in [1, 2] {
                let icon = try XCTUnwrap(MenuBarIconRenderer.iconImage(
                    text: "12", prefs: prefs, shouldShowMeetingIndicator: true, scale: CGFloat(scale)
                ))
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(icon.tiffRepresentation)))
                let badgeStart = bitmap.pixelsWide - Int(ceil(plain.size.width * CGFloat(scale)))
                // Leave the last point for antialiasing of the date outline at fractional origins.
                XCTAssertGreaterThanOrEqual(badgeStart, 3 * scale)
                let gap = max(0, badgeStart - 3 * scale)..<max(0, badgeStart - scale)
                let clear = gap.allSatisfy { x in
                    (0..<bitmap.pixelsHigh).allSatisfy { y in bitmap.colorAt(x: x, y: y)?.alphaComponent == 0 }
                }
                XCTAssertTrue(clear, "\(style), \(scale)x")
            }
            prefs.showMeetingIndicator = false
            let disabled = try XCTUnwrap(MenuBarIconRenderer.iconImage(text: "12", prefs: prefs, shouldShowMeetingIndicator: true, scale: 2))
            XCTAssertEqual(disabled.size, plain.size)
            XCTAssertEqual(disabled.tiffRepresentation, plain.tiffRepresentation, "The preference must hide the glyph")
            plainImages[style.rawValue] = plain
        }
        let classic = try XCTUnwrap(plainImages[MenuBarIconStyle.classic.rawValue])
        let compact = try XCTUnwrap(plainImages[MenuBarIconStyle.compact.rawValue])
        let minimal = try XCTUnwrap(plainImages[MenuBarIconStyle.minimal.rawValue])
        XCTAssertGreaterThan(classic.size.height, compact.size.height, "The outlined badge reserves vertical padding")
        XCTAssertGreaterThan(classic.size.width, compact.size.width, "The outline must have space around its text")
        XCTAssertEqual(minimal.size.height, compact.size.height)
        XCTAssertNotEqual(minimal.tiffRepresentation, compact.tiffRepresentation, "Filled and text-only styles must differ")
        func inkCoverage(_ image: NSImage) throws -> Double {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            var alpha: Double = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    alpha += Double(try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent)
                }
            }
            return alpha / Double(bitmap.pixelsWide * bitmap.pixelsHigh)
        }
        let filledCoverage = try inkCoverage(minimal)
        XCTAssertGreaterThan(filledCoverage, try inkCoverage(compact), "A filled badge carries more ink than text alone")
        XCTAssertGreaterThan(filledCoverage, try inkCoverage(classic), "A filled badge carries more ink than its outline")

        let today = CalendarDate(year: 2024, monthIndex: 1, day: 29)
        var dateTexts: Set<String> = []
        for (month, weekday) in [(false, false), (true, false), (false, true), (true, true)] {
            prefs.showMonthInIcon = month
            prefs.showDayOfWeekInIcon = weekday
            let text = MenuBarIconRenderer.iconText(prefs: prefs, calendar: .equinoxGregorian(), today: today)
            XCTAssertFalse(text.isEmpty)
            if !month && !weekday { XCTAssertEqual(text, "29") }
            dateTexts.insert(text)
        }
        XCTAssertEqual(dateTexts.count, 4, "Month and weekday preferences must each affect the displayed date independently")
        XCTAssertNotNil(MenuBarIconRenderer.meetingIndicatorImage(scale: 2))
        for scheme in [ColorScheme.light, .dark] {
            prefs.showMonthInIcon = true
            prefs.showDayOfWeekInIcon = true
            prefs.menuBarIconType = MenuBarIconStyle.classic.rawValue
            let preview = try XCTUnwrap(MenuBarIconRenderer.previewImage(text: "12", iconStyle: .classic, colorScheme: scheme, scale: 2))
            let pixels = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(preview.tiffRepresentation)))
            var opaqueInk: [Double] = []
            for y in 0..<pixels.pixelsHigh {
                for x in 0..<pixels.pixelsWide {
                    let color = try XCTUnwrap(pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    if color.alphaComponent > 0.99 { opaqueInk.append(luminance(color)) }
                }
            }
            XCTAssertFalse(opaqueInk.isEmpty, "The preview must contain opaque glyph pixels")
            if scheme == .dark {
                XCTAssertGreaterThan(try XCTUnwrap(opaqueInk.min()), 0.9, "Dark previews need light ink")
            } else {
                XCTAssertLessThan(try XCTUnwrap(opaqueInk.max()), 0.1, "Light previews need dark ink")
            }
            let picker = MenuBarIconPicker(prefs: prefs)
                .padding(EquinoxDesign.spacingLG)
                .frame(width: 500)
                .background(EquinoxDesign.ColorToken.surfacePrimary)
                .environment(\.colorScheme, scheme)
            try exportDesignPreview(picker, name: "menu-bar-icons-\(scheme)", width: 500, scheme: scheme)
        }
    }

    @MainActor
    func testFrameworkResourcesAreAvailableOutsideApplicationBundle() throws {
        XCTAssertNotEqual(Bundle.equinox.bundleURL, Bundle.main.bundleURL)
        XCTAssertNotNil(Bundle.equinox.image(forResource: "AppLogo"))
        let language = ProcessInfo.processInfo.environment["EQUINOX_TEST_LANGUAGE"]
            ?? Bundle.preferredLocalizations(from: ["en", "ru"], forPreferences: Locale.preferredLanguages).first
        XCTAssertEqual(Bundle.equinox.preferredLocalizations.first, language)
        XCTAssertEqual(String(localized: "New Event", bundle: .equinox),
                       language == "ru" ? "Новое событие" : "New Event",
                       "The graphics host must render the requested language, including framework strings")
        for name in ["AccentColor", "OnAccentForeground", "WeekendTint"] {
            XCTAssertNotNil(NSColor(named: name, bundle: .equinox))
        }
    }

    /// Render production components with synthetic content; attachments support visual review.
    @MainActor
    func testGroupedAllDayTitleFitsBesideTheTimeColumn() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let calendar = context.appState.calendar
        let title = "Summer exhibition at the botanical gardens and greenhouse open day in September"
        let event = context.event(start: calendar.startOfDay(for: context.now), title: title, isAllDay: true)
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            let row = AgendaEventCard(event: event, metrics: metrics, showLocation: false,
                                      now: context.now, calendar: calendar, showsTimeColumn: false)
                .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding - metrics.agendaTimeColumnWidth)
            let text = try renderedText(in: row)
            XCTAssertTrue(text.contains("September"), "\(size): \(text)")
        }
    }

    @MainActor
    func testAgendaStartTimeAlignsWithTheFirstLineOfShortAndLongTitles() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let calendar = context.appState.calendar
        let start = CalendarDate(year: 2026, monthIndex: 8, day: 29).date(in: calendar)
            .addingTimeInterval(13 * 3600 + 37 * 60)
        let clockLabel = EquinoxFormatters.shortTime(start, timeZone: calendar.timeZone)
        let digits = try XCTUnwrap(clockLabel.split(whereSeparator: \.isWhitespace).first)
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            for (title, location) in [("Review", nil), ("Review of the prototype with the entire research team", "Room 4")] {
                let event = context.event(start: start, title: title, location: location)
                let row = AgendaEventCard(event: event, metrics: metrics, showLocation: true, now: start.addingTimeInterval(-3600), calendar: calendar)
                    .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
                let doc = try renderedDocument(in: row)
                let page = try XCTUnwrap(doc.page(at: 0))
                let clock = try XCTUnwrap(doc.findString(String(digits), withOptions: []).first).bounds(for: page)
                let firstLine = try XCTUnwrap(doc.findString("Review", withOptions: []).first).bounds(for: page)
                // PDF glyph bounds include the descenders of two different system text sizes.
                XCTAssertEqual(clock.minY, firstLine.minY, accuracy: 1.5, "\(size), \(title)")
            }
        }
    }

    @MainActor
    func testOpenedAgendaEntryKeepsReadableTextWhileThePanelIsDisabled() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let metrics = SizeMetrics.metrics(for: .small)
        let event = context.event(start: context.now.addingTimeInterval(3600), title: "Review")
        for scheme in [ColorScheme.light, .dark] {
            let row = AgendaEventCard(event: event, metrics: metrics, showLocation: false,
                                      now: context.now, calendar: context.appState.calendar, showsDetails: true)
                .disabled(true)
                .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
                .background(EquinoxDesign.ColorToken.surfaceRaised)
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: row)
            renderer.scale = 2
            let pixels = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            func brightness(_ x: Int, _ y: Int) throws -> Double {
                luminance(try XCTUnwrap(pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)))
            }
            let background = try brightness(pixels.pixelsWide / 2, pixels.pixelsHigh / 2)
            let textStart = metrics.agendaTimeColumnWidth + metrics.agendaTimelineColumnWidth + 2 * EquinoxDesign.spacingXS
            // This part of the row contains only the title on the selection fill.
            let inset = Int(EquinoxDesign.spacingXS * renderer.scale)
            var contrast = 1.0
            for x in Int(textStart * renderer.scale)..<(pixels.pixelsWide / 2) {
                for y in inset..<(pixels.pixelsHigh - inset) {
                    let ink = try brightness(x, y)
                    contrast = max(contrast, (max(ink, background) + 0.05) / (min(ink, background) + 0.05))
                }
            }
            XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(scheme)")
        }
    }

    @MainActor
    func testAgendaKeepsMeetingTitleAndCountdownReadableTogether() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let now = Calendar.current.startOfDay(for: context.now).addingTimeInterval(12 * 3600)
        let title = "Сверка оценок с командой дизайна"
        let event = context.event(start: now.addingTimeInterval(45 * 60), title: title, location: "Zoom")
        let countdown = try XCTUnwrap(EquinoxFormatters.relativeTime(until: event.slotStartDate, from: now))
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            // Compare the rendered glyphs, including substitutions in the system font.
            let fullTitle = try renderedText(in: Text(title)
                .font(EquinoxDesign.agendaEventTitleFont(size: metrics.agendaEventTitleFontSize, emphasized: true))
                .fixedSize())
            XCTAssertFalse(fullTitle.isEmpty)
            let join = try renderedText(in: Text(String(localized: "Join", bundle: .equinox)).fixedSize())
            let room = "Переговорная 204"
            let soon = context.event(start: now.addingTimeInterval(10 * 60), title: title, location: room)
            let startsSoon = try XCTUnwrap(EquinoxFormatters.relativeTime(until: soon.slotStartDate, from: now))
            // An ongoing appointment can keep focus while the next video call offers Join.
            for (focused, nextCall) in [(false, false), (false, true), (true, true)] {
                let row = AgendaEventCard(event: soon, metrics: metrics, showLocation: true, now: now,
                                          calendar: .equinoxGregorian(), isFocusedEvent: focused, isNextMeeting: nextCall)
                    .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
                let text = try renderedText(in: row)
                XCTAssertEqual(text.contains(join), nextCall, "\(size): \(text)")
                XCTAssertEqual(text.contains(startsSoon), nextCall, "\(size): \(text)")
                XCTAssertTrue(text.contains(fullTitle), "\(size): \(text)")
                XCTAssertTrue(text.contains(room), "\(size): \(text)")
            }
            for showLocation in [false, true] {
                let card = AgendaEventCard(event: event, metrics: metrics, showLocation: showLocation,
                                           now: now, calendar: .equinoxGregorian(), showsCalendarName: true, isFocusedEvent: true, isNextMeeting: true)
                    .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
                let text = try renderedText(in: card)
                XCTAssertTrue(text.contains(fullTitle), "\(size): \(text)")
                XCTAssertTrue(text.contains(countdown), "\(size): \(text)")
                XCTAssertFalse(text.contains(join), "\(size): \(text)")
                XCTAssertEqual(text.contains("Zoom"), showLocation, "\(size): \(text)")
                if !showLocation { XCTAssertTrue(text.contains(event.calendarTitle), text) }
            }
            let source = "Work (Exchange)"
            let qualified = try renderedText(in: AgendaEventCard(
                event: event, metrics: metrics, showLocation: true, now: now, calendar: .equinoxGregorian(),
                showsCalendarName: true, calendarTitleWithSource: source, isFocusedEvent: true, isNextMeeting: true
            ).frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
            for label in [source, countdown, "Zoom"] { XCTAssertTrue(qualified.contains(label), "\(size): \(qualified)") }

            let single = AgendaEventCard(event: event, metrics: metrics, showLocation: true, now: now,
                                         calendar: .equinoxGregorian())
                .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
            let text = try renderedText(in: single)
            XCTAssertFalse(text.contains(event.calendarTitle))
            XCTAssertFalse(text.contains(countdown), "Later rows give the title and location priority")
            XCTAssertTrue(text.contains("Zoom"))
        }
    }

    @MainActor
    func testCalendarNameAndLongVenueShareALineInTheAgenda() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let location = "Library meeting room on the second floor by the west entrance"
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            for name in ["Studio", "Studio production and publishing schedule West"] {
                let event = context.event(start: context.now.addingTimeInterval(3600), title: "Design review",
                                          location: location, joinURL: nil, calendarTitle: name)
                let row = AgendaEventCard(event: event, metrics: metrics, showLocation: true, now: context.now,
                                          calendar: context.appState.calendar, showsCalendarName: true)
                    .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding)
                let document = try renderedDocument(in: row)
                let page = try XCTUnwrap(document.page(at: 0))
                let calendar = try XCTUnwrap(document.findString("Studio", withOptions: []).first).bounds(for: page)
                let venue = try XCTUnwrap(document.findString("Library", withOptions: []).first).bounds(for: page)
                XCTAssertLessThan(calendar.maxX, venue.minX)
                XCTAssertEqual(calendar.midY, venue.midY, accuracy: 1)
                if name.hasSuffix("West") {
                    XCTAssertFalse(document.findString("West", withOptions: []).isEmpty, "\(size)")
                }
            }
        }
    }

    @MainActor
    func testAgendaInvitationNotesKeepTimeLocationAndCalendarReadable() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let start = context.now.addingTimeInterval(10 * 60)
        let calendar = context.appState.displayCalendar
        let countdown = try XCTUnwrap(EquinoxFormatters.relativeTime(until: start, from: context.now, calendar: calendar))
        let source = "Work (Exchange)"
        let notes: [(EventParticipationStatus, String)] = [
            (.pending, String(localized: "No reply yet", bundle: .equinox)),
            (.tentative, String(localized: "Maybe", bundle: .equinox)),
            (.delegated, String(localized: "Delegated", bundle: .equinox))
        ]
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            func row(_ response: EventParticipationStatus?) throws -> String {
                let event = context.event(start: start, title: "Design review", location: "Room 2", participationStatus: response)
                return try renderedText(in: AgendaEventCard(
                    event: event, metrics: metrics, showLocation: true, now: context.now, calendar: calendar,
                    calendarTitleWithSource: source, isFocusedEvent: true, isNextMeeting: true
                ).frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
            }
            let ordinary = try row(nil)
            XCTAssertEqual(try row(.accepted), ordinary)
            XCTAssertEqual(try row(.unknown), ordinary)
            for (status, note) in notes {
                let text = try row(status)
                let visibleNote = try renderedText(in: Text(verbatim: note).fixedSize())
                XCTAssertFalse(ordinary.contains(visibleNote), ordinary)
                for label in [visibleNote, countdown, "Room 2", source, "Design review"] {
                    XCTAssertTrue(text.contains(label), "\(size), \(status): \(text)")
                }
            }
        }
        let metrics = SizeMetrics.metrics(for: .small)
        func inspector(_ status: EventParticipationStatus?) throws -> String {
            let event = context.event(start: start, participationStatus: status)
            return try renderedText(in: EventDetailHeroHeader(event: event, calendar: calendar, now: context.now, metrics: metrics)
                .frame(width: metrics.sheetWidth - 2 * ModalDesign.contentPadding))
        }
        XCTAssertEqual(try inspector(.unknown), try inspector(nil))
        XCTAssertTrue(try inspector(.pending).contains(EventParticipationStatus.pending.detailStatusLabel))
    }

    @MainActor
    func testMeetingActionAndProviderRemainLegibleAtEveryDrawerWidth() throws {
        let url = try XCTUnwrap(URL(string: "https://teams.microsoft.com/meet/123"))
        let provider = JoinURLPresentation.meetingDisplayName(for: url)
        let title = String(localized: "Join Meeting", bundle: .equinox)
        let expectedTitle = try renderedText(in: Text(verbatim: title).font(.body.weight(.semibold)).fixedSize())
        let expectedProvider = try renderedText(in: Text(verbatim: provider).font(.callout).fixedSize())
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            let rowWidth = metrics.sheetWidth - 2 * ModalDesign.contentPadding
            let button = EquinoxJoinButton(url: url, accessibilityTitle: title, metrics: metrics, isUrgent: true) {}
                .frame(width: rowWidth - EquinoxDesign.spacingSM - metrics.meetingActionHeight)
            let text = try renderedText(in: button)
            XCTAssertTrue(text.contains(expectedTitle), "\(size): \(text)")
            XCTAssertTrue(text.contains(expectedProvider), "\(size): \(text)")
        }
    }

    @MainActor
    func testAgendaRendersRealEndpointsAndInclusiveDatesForEventsSpanningDays() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let calendar = Calendar.equinoxGregorian(locale: EquinoxFormatters.appLocale, timeZone: zone)
        let first = CalendarDate(year: 2026, monthIndex: 11, day: 31)
        let midnight = first.date(in: calendar)
        let last = first.addingDays(2).date(in: calendar)
        let metrics = SizeMetrics.metrics(for: .small)
        func rows(from start: Date, until end: Date, allDay: Bool, now: Date? = nil) throws -> [String] {
            let fields = EventKitEventFields(
                eventIdentifier: "trip", calendarItemIdentifier: "trip", title: "Trip", location: nil,
                notes: nil, url: nil, startDate: start, endDate: end, isAllDay: allDay,
                calendarIdentifier: "family", calendarTitle: "Family", isRecurring: false,
                allowsContentModifications: true, participationRawValue: nil
            )
            let slots = layoutEventDaySlots(event: EventLayoutInput(startDate: start, endDate: end, isAllDay: allDay),
                                            rangeStart: midnight, rangeEnd: first.addingDays(3).date(in: calendar), calendar: calendar)
            return try slots.map { slot in
                let event = DayEventMapping.dayEvent(from: fields, calendarColorComponents: (0, 0, 1, 1),
                                                     slot: slot, joinURL: nil, sourceJoinURL: nil)
                return try renderedText(in: AgendaEventCard(event: event, metrics: metrics, showLocation: false,
                                                            now: now ?? midnight, calendar: calendar, showsCalendarName: true)
                    .frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
            }
        }
        let start = midnight.addingTimeInterval(23.5 * 3600)
        let end = last.addingTimeInterval(1.25 * 3600)
        let timed = try rows(from: start, until: end, allDay: false)
        let allDay = try rows(from: midnight, until: first.addingDays(3).date(in: calendar), allDay: true)
        XCTAssertEqual(timed.count, 3)
        XCTAssertEqual(allDay.count, 3)
        for (text, endpoint, label) in [
            (try XCTUnwrap(timed.first), start, String(localized: "Starts", bundle: .equinox)),
            (try XCTUnwrap(timed.last), end, String(localized: "Ends", bundle: .equinox))
        ] {
            for expected in [label, EquinoxFormatters.shortTime(endpoint, timeZone: zone)] {
                XCTAssertTrue(text.contains(try renderedText(in: Text(verbatim: expected).fixedSize())), text)
            }
        }
        let interval = EquinoxFormatters.dateRange(from: first, through: first.addingDays(2))
        let expected = try renderedText(in: Text(verbatim: interval).fixedSize())
        for text in allDay + timed.dropFirst().dropLast() {
            XCTAssertTrue(text.contains(expected), text)
        }

        let justAfterMidnight = first.addingDays(1).date(in: calendar).addingTimeInterval(4 * 60)
        let now = justAfterMidnight.addingTimeInterval(-15 * 60)
        let overnight = try XCTUnwrap(rows(from: start, until: justAfterMidnight, allDay: false, now: now).first)
        let remaining = try XCTUnwrap(EquinoxFormatters.timeRemaining(until: justAfterMidnight, from: now, calendar: calendar))
        XCTAssertTrue(overnight.contains(try renderedText(in: Text(verbatim: remaining).fixedSize())), overnight)

        let instant = try XCTUnwrap(rows(from: start, until: start, allDay: false).first)
        let clock = EquinoxFormatters.shortTime(start, timeZone: zone)
        let clockText = try renderedText(in: Text(verbatim: clock).fixedSize())
        XCTAssertEqual(instant.components(separatedBy: clockText).count - 1, 1, instant)
    }

    @MainActor
    func testInstantMarkerOccupiesTheSameColumnAsAnIntervalStripe() throws {
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            for instant in [false, true] {
                let row = AgendaRowColumns(time: "12:15", subtitle: instant ? nil : "12:45", metrics: metrics,
                                           calendarColor: .blue, isEmphasized: false, isInstant: instant) {
                    Text(verbatim: "Deadline")
                }
                .frame(width: metrics.panelWidth)
                .background(.white)
                .environment(\.colorScheme, .light)
                let renderer = ImageRenderer(content: row)
                renderer.scale = 2
                let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                let center = Int((metrics.agendaTimeColumnWidth + metrics.agendaTimelineColumnWidth / 2) * renderer.scale)
                let ink = (0..<bitmap.pixelsHigh).filter { y in
                    guard let c = bitmap.colorAt(x: center, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return c.blueComponent - c.redComponent > 0.4
                }
                XCTAssertFalse(ink.isEmpty, "\(size), instant=\(instant)")
                let timeFontHeight = Int(metrics.agendaTimeFontSize * renderer.scale)
                XCTAssertEqual(ink.count < timeFontHeight, instant, "\(size), ink height \(ink.count)")
            }
        }
    }

    @MainActor
    func testAgendaAndInspectorKeepClockOffsetsAndDurationsLegible() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let context = try CalendarTestContext(timeZone: zone)
        defer { context.cleanUp() }
        let calendar = context.appState.calendar
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T08:45:00Z"))
        let end = start.addingTimeInterval(30 * 60)
        let event = context.event(start: start, end: end, isRecurring: false, joinURL: nil)
        let offsets = try XCTUnwrap(EquinoxFormatters.clockChangeOffsets(from: start, to: end, timeZone: zone))
        let duration = try XCTUnwrap(EquinoxFormatters.eventDurationLabel(for: event, calendar: calendar))
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            let agenda = try renderedText(in: AgendaEventCard(event: event, metrics: metrics, showLocation: false,
                now: end, calendar: calendar).frame(width: metrics.panelWidth - 2 * EquinoxDesign.panelPadding))
            let detail = try renderedText(in: EventDetailHeroHeader(event: event, calendar: calendar, now: end, metrics: metrics)
                .frame(width: metrics.sheetWidth - 2 * ModalDesign.contentPadding))
            for label in [offsets.start, offsets.end] {
                let expected = try renderedText(in: Text(verbatim: label).fixedSize())
                XCTAssertTrue(agenda.contains(expected), "\(size): \(agenda)")
                XCTAssertTrue(detail.contains(expected), "\(size): \(detail)")
            }
            XCTAssertTrue(detail.contains(try renderedText(in: Text(verbatim: duration).fixedSize())), detail)
        }
        let first = calendar.startOfDay(for: start)
        let previousEvening = first.addingTimeInterval(-3600)
        let overnight = context.event(start: previousEvening, end: end, isRecurring: false, joinURL: nil)
        let compact = SizeMetrics.metrics(for: .small)
        let inspector = try renderedText(in: EventDetailHeroHeader(event: overnight, calendar: calendar, now: start, metrics: compact)
            .frame(width: compact.sheetWidth - 2 * ModalDesign.contentPadding))
        for (date, offset) in [(previousEvening, offsets.start), (end, offsets.end)] {
            let day = EquinoxFormatters.compactWeekdayDate(CalendarDate(date: date, calendar: calendar))
            for label in [day, offset] {
                let expected = try renderedText(in: Text(verbatim: label).fixedSize())
                XCTAssertTrue(inspector.contains(expected), inspector)
            }
        }
        let next = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: first))
        let last = try XCTUnwrap(calendar.date(byAdding: .day, value: 3, to: first))
        let trip = context.event(start: first, end: last, isAllDay: true)
        let days = try XCTUnwrap(EquinoxFormatters.eventDuration(from: first, to: last, isAllDay: true, calendar: calendar))
        let itinerary = try renderedText(in: EventDetailHeroHeader(event: trip, calendar: calendar, now: start, metrics: .metrics(for: .small))
            .frame(width: SizeMetrics.metrics(for: .small).sheetWidth - 2 * ModalDesign.contentPadding))
        XCTAssertTrue(itinerary.contains(try renderedText(in: Text(verbatim: days).fixedSize())), itinerary)
        XCTAssertFalse(itinerary.contains(offsets.start))
        XCTAssertNil(EquinoxFormatters.eventDurationLabel(for: context.event(start: first, end: next, isAllDay: true), calendar: calendar))
        XCTAssertNil(EquinoxFormatters.eventDurationLabel(for: context.event(start: end, end: end), calendar: calendar))
    }

    @MainActor
    func testRecurringEventKeepsItsStatusAndFullDateInEveryInspectorSize() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let calendar = context.appState.calendar
        let day = CalendarDate(year: 2026, monthIndex: 8, day: 29)
        let start = day.date(in: calendar).addingTimeInterval(13.5 * 3600)
        let event = context.event(start: start, isRecurring: true, participationStatus: .accepted, allowsContentModifications: false)
        let now = start.addingTimeInterval(25 * 60)
        let remaining = try XCTUnwrap(EquinoxFormatters.timeRemaining(until: event.endDate, from: now, calendar: calendar))
        let duration = try XCTUnwrap(EquinoxFormatters.eventDurationLabel(for: event, calendar: calendar))
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            let text = try renderedText(in: EventDetailHeroHeader(event: event, calendar: calendar, now: now, metrics: metrics)
                .frame(width: metrics.sheetWidth - 2 * ModalDesign.contentPadding))
            for label in [EquinoxFormatters.fullDate(day), duration, remaining, EventParticipationStatus.accepted.detailStatusLabel,
                          String(localized: "Repeats", bundle: .equinox), String(localized: "Read Only", bundle: .equinox)] {
                let expected = try renderedText(in: Text(verbatim: label).fixedSize())
                XCTAssertTrue(text.contains(expected), "\(size): \(expected) in \(text)")
            }
        }
    }

    @MainActor
    func testEventDocumentKeepsTheReadableFilenameAndHostAtEveryWidth() throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let name = "Цветопробы для октябрьского выпуска.pdf"
        let url = try XCTUnwrap(URL(string: "https://papers.example.com/teams/editions/print/\(name)?source=invite#page=6"))
        let event = context.event(start: context.now, url: url, joinURL: nil)
        let filename = try renderedText(in: Text(verbatim: name).fontWeight(.medium).fixedSize())
        let page = try XCTUnwrap(URL(string: "https://studio.example.com/events/september/open-studio/photography/calendar?source=invite"))
        let website = context.event(start: context.now, url: page, joinURL: nil)
        for size in SizePreference.allCases {
            let width = SizeMetrics.metrics(for: size).sheetWidth - 2 * ModalDesign.contentPadding
            let text = try renderedText(in: EventDetailMetadataCard(event: event).frame(width: width))
            XCTAssertTrue(text.contains(filename), "\(size): \(text)")
            XCTAssertTrue(text.contains("papers.example.com"), text)
            XCTAssertFalse(text.contains("invite"), text)
            let link = try renderedText(in: EventDetailMetadataCard(event: website).frame(width: width))
            XCTAssertTrue(link.contains("studio.example.com"), link)
            XCTAssertTrue(link.contains("calendar"), link)
            XCTAssertFalse(link.contains("invite"), link)
        }
    }

    @MainActor
    func testCompactEventDetailsKeepBothDatesAndTimesAcrossMidnight() throws {
        let context = try CalendarTestContext(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")))
        defer { context.cleanUp() }
        let calendar = context.appState.calendar
        let first = CalendarDate(year: 2026, monthIndex: 11, day: 31)
        let start = first.date(in: calendar).addingTimeInterval(23.5 * 3600)
        let event = context.event(start: start, end: start.addingTimeInterval(8.25 * 3600), location: "Room 12")
        let now = start.addingTimeInterval(-9.5 * 3600)
        let width = SizeMetrics.metrics(for: .small).sheetWidth - 2 * ModalDesign.contentPadding
        let text = try renderedText(in: VStack {
            EventDetailHeroHeader(event: event, calendar: calendar, now: now, metrics: .metrics(for: .small))
            EventDetailMetadataCard(event: event)
        }.frame(width: width))
        for (field, day, time) in [(String(localized: "Starts", bundle: .equinox), first, start),
                                   (String(localized: "Ends", bundle: .equinox), first.addingDays(1), event.endDate)] {
            for label in [field, EquinoxFormatters.compactWeekdayDate(day),
                          EquinoxFormatters.shortTime(time, timeZone: calendar.timeZone)] {
                let expected = try renderedText(in: Text(verbatim: label).fixedSize())
                XCTAssertFalse(expected.isEmpty)
                XCTAssertTrue(text.contains(expected), "\(expected) in \(text)")
            }
        }
        XCTAssertTrue(text.contains("Room 12"), text)
        let duration = try XCTUnwrap(EquinoxFormatters.eventDurationLabel(for: event, calendar: calendar))
        let countdown = try XCTUnwrap(EquinoxFormatters.relativeTime(until: start, from: now, calendar: calendar))
        for label in [String(localized: "Duration", bundle: .equinox), duration, countdown] {
            let expected = try renderedText(in: Text(verbatim: label).fixedSize())
            XCTAssertTrue(text.contains(expected), "\(expected) in \(text)")
        }
    }

    @MainActor
    func testCalendarAndAgendaRenderAcrossSizesAndThemes() throws {
        let calendar = Calendar.equinoxGregorian()
        let day = CalendarDate(year: 2026, monthIndex: 8, day: 8)
        let start = day.date(in: calendar).addingTimeInterval(9 * 3600)
        let event = DayEvent(
            id: "design-preview", eventIdentifier: nil, calendarItemIdentifier: "design-preview",
            title: "Обсуждение запуска новой версии приложения", location: "Переговорная • Москва",
            notes: nil, url: nil, startDate: start, endDate: start.addingTimeInterval(3600),
            slotStartDate: start, slotEndDate: start.addingTimeInterval(3600),
            isEventAllDay: false, isSlotAllDay: false, joinURL: nil,
            calendarIdentifier: "work", calendarTitle: "Рабочий календарь команды",
            calendarColorRed: 0.25, calendarColorGreen: 0.5, calendarColorBlue: 0.75,
            calendarColorAlpha: 1, isRecurring: false, allowsContentModifications: false,
            participationStatus: nil
        )
        for size in SizePreference.allCases {
            let metrics = SizeMetrics.metrics(for: size)
            for showsLocation in [false, true] {
                let row = AgendaEventCard(event: event, metrics: metrics, showLocation: showsLocation, now: start,
                                          calendar: calendar)
                    .frame(width: metrics.panelWidth - EquinoxDesign.panelPadding * 2)
                    .environment(\.locale, Locale(identifier: "ru_RU"))
                let rowImage = try XCTUnwrap(ImageRenderer(content: row).nsImage)
                XCTAssertLessThan(rowImage.size.height, metrics.agendaRowMinHeight * 2,
                                  "A long title must not wrap the relative-time badge vertically")
            }
            for scheme in [ColorScheme.light, .dark] {
                let content = VStack(spacing: EquinoxDesign.spacingSM) {
                    HStack(spacing: EquinoxDesign.spacingXS) {
                        ForEach(0..<7) { index in
                            DayCellView(
                                date: CalendarDate(year: 2026, monthIndex: 8, day: index + 7),
                                isToday: index == 1, isSelected: index == 2,
                                isKeyboardFocused: index == 2, isInCurrentMonth: index != 0,
                                eventCount: 5, dotColors: [.blue, .green, .orange],
                                metrics: metrics, calendar: calendar, onSelect: {}, onOpenEvent: { _ in }
                            )
                        }
                    }
                    AgendaSectionHeader(date: day, calendar: calendar, now: start, metrics: metrics,
                                        eventCount: 2, isSelected: true)
                    AgendaEventCard(event: event, metrics: metrics, showLocation: false, now: start, calendar: calendar)
                    AgendaEventCard(event: event, metrics: metrics, showLocation: true, now: start.addingTimeInterval(-3600),
                                    calendar: calendar)
                }
                .padding(EquinoxDesign.panelPadding)
                .frame(width: metrics.panelWidth)
                .background(EquinoxDesign.ColorToken.surfacePrimary)
                .environment(\.colorScheme, scheme)
                .environment(\.locale, Locale(identifier: "ru_RU"))
                try exportDesignPreview(content, name: "components-\(size.rawValue)-\(scheme)", width: metrics.panelWidth, scheme: scheme)
                let details = VStack(alignment: .leading, spacing: EquinoxDesign.spacingLG) {
                    EventDetailHeroHeader(event: event, calendar: calendar, now: start, metrics: metrics)
                    EventDetailMetadataCard(event: event)
                    EventDetailNotesCard(notes: "Обсудить готовность релиза и результаты проверки интерфейса.")
                }
                .padding(ModalDesign.contentPadding)
                .frame(width: metrics.sheetWidth)
                .background(EquinoxDesign.ColorToken.surfacePrimary)
                .environment(\.colorScheme, scheme)
                try exportDesignPreview(details, name: "details-\(size.rawValue)-\(scheme)", width: metrics.sheetWidth, scheme: scheme)
            }
        }
    }

    @MainActor
    private func exportDesignPreview<Content: View>(_ content: Content, name: String, width: CGFloat, scheme: ColorScheme) throws {
        let view = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        XCTAssertEqual(image.size.width, width, accuracy: 1)
        XCTAssertGreaterThan(image.size.height, 0)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .deleteOnSuccess
        add(attachment)

    }

}

/// Read the glyphs SwiftUI drew, including any truncation applied during layout.
@MainActor
func renderedText(in content: some View, proposal: ProposedViewSize = .unspecified) throws -> String {
    let document = try renderedDocument(in: content, proposal: proposal)
    return try XCTUnwrap(document.string)
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

@MainActor
private func renderedDocument(in content: some View, proposal: ProposedViewSize = .unspecified) throws -> PDFDocument {
    let data = NSMutableData()
    let consumer = try XCTUnwrap(CGDataConsumer(data: data))
    let renderer = ImageRenderer(content: content)
    renderer.proposedSize = proposal
    renderer.render { size, draw in
        var bounds = CGRect(origin: .zero, size: size)
        guard let context = CGContext(consumer: consumer, mediaBox: &bounds, nil) else { return }
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
    }
    return try XCTUnwrap(PDFDocument(data: data as Data))
}
