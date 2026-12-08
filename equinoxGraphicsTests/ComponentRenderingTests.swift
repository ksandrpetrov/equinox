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
                    isMonthBoundaryStart: false, isMonthBoundaryEnd: false, eventCount: count ?? dots?.count ?? 0,
                    dotColors: dots, metrics: metrics, calendar: calendar, onSelect: {}, onDoubleClick: {}
                )
                .frame(width: metrics.cellSize, height: metrics.cellSize)
            }
            XCTAssertEqual(try renderedText(in: cell(dots: nil)), String(number))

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
                    try exportDesignPreview(content, name: "banner-\(style)-\(presentation)-\(scheme)", width: 320)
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
            let preview = try XCTUnwrap(MenuBarIconRenderer.previewImage(text: "12", prefs: prefs, colorScheme: scheme))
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
            try exportDesignPreview(picker, name: "menu-bar-icons-\(scheme)", width: 500)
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
                let row = AgendaEventCard(event: event, metrics: metrics, showLocation: showsLocation, now: start)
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
                                isMonthBoundaryStart: false, isMonthBoundaryEnd: false,
                                eventCount: 5, dotColors: [.blue, .green, .orange],
                                metrics: metrics, calendar: calendar, onSelect: {}, onDoubleClick: {}
                            )
                        }
                    }
                    AgendaSectionHeader(date: day, calendar: calendar, now: start, metrics: metrics,
                                        eventCount: 2, isSelected: true)
                    AgendaEventCard(event: event, metrics: metrics, showLocation: false, now: start)
                    AgendaEventCard(event: event, metrics: metrics, showLocation: true, now: start.addingTimeInterval(-3600))
                }
                .padding(EquinoxDesign.panelPadding)
                .frame(width: metrics.panelWidth)
                .background(EquinoxDesign.ColorToken.surfacePrimary)
                .environment(\.colorScheme, scheme)
                .environment(\.locale, Locale(identifier: "ru_RU"))
                try exportDesignPreview(content, name: "components-\(size.rawValue)-\(scheme)", width: metrics.panelWidth)
                let details = VStack(alignment: .leading, spacing: EquinoxDesign.spacingLG) {
                    EventDetailHeroHeader(event: event)
                    EventDetailMetadataCard(rows: [
                        EventDetailMetadataRowModel(symbol: "clock", title: "Когда", value: "8 сентября, 09:00–10:00"),
                        EventDetailMetadataRowModel(symbol: "mappin", title: "Место", value: "Переговорная • Москва")
                    ])
                    EventDetailNotesCard(notes: "Обсудить готовность релиза и результаты проверки интерфейса.")
                }
                .padding(ModalDesign.contentPadding)
                .frame(width: metrics.sheetWidth)
                .background(EquinoxDesign.ColorToken.surfacePrimary)
                .environment(\.colorScheme, scheme)
                try exportDesignPreview(details, name: "details-\(size.rawValue)-\(scheme)", width: metrics.sheetWidth)
            }
        }
    }

    @MainActor
    private func exportDesignPreview<Content: View>(_ content: Content, name: String, width: CGFloat) throws {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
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
