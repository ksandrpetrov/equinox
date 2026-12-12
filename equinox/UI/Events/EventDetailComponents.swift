import SwiftUI

struct EventDetailHeroHeader: View {
    let event: DayEvent
    let calendar: Calendar
    let now: Date
    let metrics: SizeMetrics
    @State private var titleIsTruncated = false
    @State private var showsFullTitle = false

    private var isDeclined: Bool {
        event.participationStatus == .declined
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
            HStack(alignment: .top, spacing: EquinoxDesign.spacingXS) {
                Text(verbatim: EquinoxFormatters.eventTitle(event.title))
                    .font(EquinoxDesign.calendarTitleFont(size: metrics.calendarTitleFontSize))
                    .foregroundStyle(isDeclined ? EquinoxDesign.ColorToken.textSecondary : .primary)
                    .strikethrough(isDeclined)
                    .lineLimit(showsFullTitle ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .onPreferenceChange(Text.LayoutKey.self) { layouts in
                        titleIsTruncated = layouts.contains { $0.layout.isTruncated }
                    }

                if titleIsTruncated || showsFullTitle {
                    PanelIconButton(
                        symbol: showsFullTitle ? "chevron.up" : "chevron.down",
                        help: showsFullTitle
                            ? String(localized: "Collapse title", bundle: .equinox, comment: "Collapse a long event title")
                            : String(localized: "Show full title", bundle: .equinox, comment: "Expand a long event title"),
                        buttonSize: metrics.toolbarButtonSize
                    ) {
                        showsFullTitle.toggle()
                    }
                }
            }

            EventDetailSchedule(event: event, calendar: calendar, now: now)

            if event.knownParticipationStatus != nil || event.isRecurring || !event.allowsContentModifications {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingMD) { eventLabels }
                    VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) { eventLabels }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var eventLabels: some View {
        if let status = event.knownParticipationStatus {
            EventDetailStatusLabel(status: status)
        }
        if event.isRecurring {
            Label(String(localized: "Repeats", bundle: .equinox, comment: "This event is part of a series"), systemImage: "repeat")
                .font(.subheadline)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .fixedSize()
        }
        if !event.allowsContentModifications {
            Label(String(localized: "Read Only", bundle: .equinox, comment: "Calendar is read only"), systemImage: "lock")
                .font(.subheadline)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .fixedSize()
        }
    }
}

struct EventDetailCalendarLabel: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: EquinoxDesign.spacingXS) {
            CalendarColorDot(color: color)
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
    }
}

struct EventDetailStatusLabel: View {
    let status: EventParticipationStatus

    var body: some View {
        Label(status.detailStatusLabel, systemImage: status.symbolName)
            .font(.subheadline)
            .foregroundStyle(status.chipForeground)
            .fixedSize()
    }
}

struct EventDetailMetadataCard: View {
    let event: DayEvent
    var pasteboard: NSPasteboard = .general
    var resolveEvent: (DayEvent) -> DayEvent? = { $0 }
    @Environment(\.openURL) private var openURL

    private struct Materials {
        let location: JoinURLPresentation.Location?
        let link: URL?
        let nameAndAddress: String?

        init(_ event: DayEvent) {
            location = JoinURLPresentation.location(event.location, joinURL: event.joinURL,
                                                    sourceJoinURL: event.sourceJoinURL, showsProvider: false)?.recognizingPostalAddress()
            link = JoinURLPresentation.supplementalEventURL(eventURL: event.url, sourceJoinURL: event.sourceJoinURL ?? event.joinURL,
                                                           locationURL: location?.destination)
            if let location, location.url == nil, let address = location.address, location.title != address {
                nameAndAddress = event.location
            } else {
                nameAndAddress = nil
            }
        }

        var writtenVenue: JoinURLPresentation.Location? { location?.destination == nil ? location : nil }
    }

    private var currentMaterials: Materials? { resolveEvent(event).map(Materials.init) }

    private var mapSearchTitle: String {
        String(localized: "Search in Maps", bundle: .equinox, comment: "Search Maps for the written venue")
    }

    var body: some View {
        let materials = Materials(event)
        if materials.location != nil || materials.link != nil {
            VStack(spacing: 0) {
                if let location = materials.location {
                    if let url = location.destination {
                        eventLink(url, location: location, canCopyNameAndAddress: materials.nameAndAddress != nil)
                    } else {
                        let search = location.mapSearchURL
                        row(symbol: "mappin.and.ellipse", mapSearch: search) {
                            venueText(location.title)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .accessibilityLabel(String(localized: "Location", bundle: .equinox, comment: "Event detail metadata label"))
                                .accessibilityValue(location.title)
                        }
                        .contentShape(Rectangle())
                        .contextMenu {
                            if search != nil {
                                Button {
                                    if let url = currentMaterials?.writtenVenue?.mapSearchURL { openURL(url) }
                                } label: {
                                    Label(mapSearchTitle, systemImage: "map")
                                }
                            }
                            EventCopyButton(text: { currentMaterials?.writtenVenue?.title },
                                            title: String(localized: "Copy Location", bundle: .equinox, comment: "Copy the complete written venue"),
                                            pasteboard: pasteboard)
                        }
                    }
                }
                if let link = materials.link {
                    if materials.location != nil {
                        SettingsDivider().padding(.leading, EquinoxDesign.ControlWidth.metadataIcon + EquinoxDesign.spacingSM)
                    }
                    eventLink(link)
                }
            }
            .padding(.horizontal, EquinoxDesign.spacingSM)
            .padding(.vertical, EquinoxDesign.spacingXS)
            .background(EquinoxDesign.ColorToken.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous))
        }
    }

    private func venueText(_ title: String) -> Text {
        // Keep directions in the same selectable text as the venue name.
        var text = AttributedString(title)
        if let newline = text.characters.firstIndex(where: \.isNewline) {
            text[..<newline].font = .body.weight(.medium)
            text[newline...].font = .subheadline
            text[newline...].foregroundColor = EquinoxDesign.ColorToken.textSecondary
        }
        return Text(text)
    }

    private func eventLink(_ url: URL, location: JoinURLPresentation.Location? = nil, canCopyNameAndAddress: Bool = false) -> some View {
        let document = location == nil ? JoinURLPresentation.documentLabel(for: url) : nil
        let title = location?.title ?? document?.name ?? JoinURLPresentation.linkTitle(for: url)
        let address = location?.address
        let subtitle = document?.host ?? (address == title ? nil : address)
        let symbol = location != nil ? "mappin.and.ellipse" : (document == nil ? "link" : "doc")
        let isPostalAddress = address != nil && location?.url == nil
        let mapsAction = String(localized: "Show in Maps", bundle: .equinox, comment: "Open the written address in Apple Maps")
        let purpose = location == nil ? nil : String(localized: "Location", bundle: .equinox, comment: "Event detail metadata label")
        return Link(destination: url) {
            row(symbol: symbol, color: EquinoxDesign.ColorToken.actionText) {
                HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                    if location == nil, document == nil, url.host() != nil, let slash = title.firstIndex(of: "/") {
                        ViewThatFits(in: .horizontal) {
                            Text(verbatim: title).fixedSize()
                            linkLabel(String(title[..<slash]), subtitle: String(title[slash...]), subtitleLimit: 2)
                        }
                    } else {
                        linkLabel(title, subtitle: subtitle, address: address)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(EquinoxDesign.ColorToken.actionText)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelButtonStyle())
        .help(isPostalAddress ? mapsAction : url.absoluteString)
        .accessibilityLabel([purpose, title, subtitle].compactMap { $0 }.joined(separator: ", "))
        .contextMenu {
            if address != nil {
                EventCopyButton(text: { currentMaterials?.location?.address }, title: String(localized: "Copy Address", bundle: .equinox, comment: "Copy the readable venue address"),
                                pasteboard: pasteboard)
                if canCopyNameAndAddress {
                    EventCopyButton(text: { currentMaterials?.nameAndAddress },
                                    title: String(localized: "Copy Name and Address", bundle: .equinox, comment: "Copy the full written location"),
                                    pasteboard: pasteboard)
                }
            }
            EventCopyButton(text: {
                let current = currentMaterials
                return (location == nil ? current?.link : current?.location?.destination)?.absoluteString
            }, title: String(localized: "Copy Link", bundle: .equinox, comment: "Copy the complete event link"),
                            pasteboard: pasteboard)
        }
    }

    private func linkLabel(_ title: String, subtitle: String?, address: String? = nil, subtitleLimit: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
            Text(verbatim: title)
                .fontWeight(subtitle == nil ? .regular : .medium)
                .lineLimit(title == address ? nil : 2)
                .truncationMode(address == nil ? .middle : .tail)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(verbatim: subtitle)
                    .font(.subheadline)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .lineLimit(subtitleLimit)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(symbol: String, color: Color = EquinoxDesign.ColorToken.textSecondary, mapSearch: URL? = nil,
                     @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: EquinoxDesign.ControlWidth.metadataIcon)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
            if let mapSearch {
                Link(destination: mapSearch) {
                    HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
                        Text(String(localized: "Maps", bundle: .equinox, comment: "Short action to find an event venue in Maps"))
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(EquinoxDesign.ColorToken.actionText)
                    .fixedSize()
                    .frame(minHeight: EquinoxDesign.ControlWidth.metadataIcon)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PanelButtonStyle())
                .help(mapSearchTitle)
                .accessibilityLabel(mapSearchTitle)
                .accessibilityValue(event.location ?? "")
            }
        }
        .padding(.trailing, EquinoxDesign.spacingXS)
        .padding(.vertical, EquinoxDesign.spacingSM)
    }
}

struct EventCopyButton: View {
    enum Presentation {
        case menu
        case icon(size: CGFloat, confirmation: String?)
    }

    let text: () -> String?
    let title: String
    let pasteboard: NSPasteboard
    var presentation: Presentation = .menu
    var onCopy: ((Bool) -> Void)?

    var body: some View {
        switch presentation {
        case .menu:
            Button(action: copy) { Label(title, systemImage: "doc.on.doc") }
        case let .icon(size, confirmation):
            PanelIconButton(symbol: confirmation == nil ? "doc.on.doc" : "checkmark",
                            help: confirmation ?? title, accessibilityLabel: title,
                            buttonSize: size, action: copy)
                .background {
                    RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM, style: .continuous)
                        .fill(EquinoxDesign.ColorToken.interactionRest)
                }
                .accessibilityValue(confirmation ?? "")
        }
    }

    private func copy() {
        guard let text = text() else { return }
        pasteboard.clearContents()
        let copied = pasteboard.setString(text, forType: .string)
        onCopy?(copied)
    }
}

private struct EventDetailSchedule: View {
    let event: DayEvent
    let calendar: Calendar
    let now: Date

    var body: some View {
        let start = event.startDate
        let end = event.endDate
        let last = event.isEventAllDay ? inclusiveAllDayEnd(start: start, end: end, calendar: calendar) : end
        let sameDay = calendar.isSameCivilDay(start, last)
        let duration = EquinoxFormatters.eventDurationLabel(for: event, calendar: calendar)
        let timing = relativeTime
        let durationText = if let duration, !event.isEventAllDay {
            String(format: String(localized: "%@ total", bundle: .equinox, comment: "Full duration in the event inspector"), duration)
        } else {
            duration
        }
        let offsets = event.isEventAllDay ? nil
            : EquinoxFormatters.clockChangeOffsets(from: start, to: end, timeZone: calendar.timeZone)
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
            if event.isEventAllDay {
                scheduleLabel(dateDescription(from: start, through: last))
                let allDay = String(localized: "All-day", bundle: .equinox, comment: "An event without a specific time")
                Text(verbatim: [allDay, duration].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            } else if sameDay && offsets == nil {
                let time = EquinoxFormatters.timeRange(from: start, to: end, timeZone: calendar.timeZone)
                clockRow(time, duration: duration, timing: timing)
            } else {
                Grid(alignment: .leading, horizontalSpacing: EquinoxDesign.spacingSM, verticalSpacing: EquinoxDesign.spacingXS) {
                    endpoint(String(localized: "Starts", bundle: .equinox, comment: "Start of an event"), date: start,
                             offset: offsets?.start, showsDate: !sameDay)
                    endpoint(String(localized: "Ends", bundle: .equinox, comment: "End of an event"), date: end,
                             offset: offsets?.end, showsDate: !sameDay)
                    if let duration {
                        GridRow(alignment: .firstTextBaseline) {
                            Text(String(localized: "Duration", bundle: .equinox, comment: "Full duration of an event"))
                                .font(.subheadline)
                                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                            Text(verbatim: duration)
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
                            if let timing {
                                relativeLabel(timing)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                    } else if let timing {
                        relativeLabel(timing)
                    }
                }
            }
            if sameDay && !event.isEventAllDay {
                Text(verbatim: dateDescription(from: start, through: last))
                    .font(.callout)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(String(localized: "When", bundle: .equinox, comment: "Event detail metadata label"))
        .accessibilityValue([EquinoxFormatters.eventInterval(for: event, calendar: calendar), timing, durationText]
            .compactMap { $0 }.joined(separator: ", "))
    }

    // The inspector describes the whole occurrence, even when opened from a different day's slot.
    private var relativeTime: String? {
        guard !event.isEventAllDay, event.participationStatus != .declined else { return nil }
        if now < event.startDate {
            return EquinoxFormatters.relativeTime(until: event.startDate, from: now, calendar: calendar)
        }
        return EquinoxFormatters.timeRemaining(until: event.endDate, from: now, calendar: calendar)
    }

    private func relativeLabel(_ text: String) -> some View {
        EventRelativeTimeLabel(text: text, isCurrent: event.startDate <= now)
            .font(.callout)
    }

    private func clockRow(_ time: String, duration: String?, timing: String?) -> some View {
        let interval = HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
            scheduleLabel(time)
            if let duration {
                Text(verbatim: "· " + duration)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                interval.fixedSize()
                if let timing {
                    Spacer(minLength: 0)
                    relativeLabel(timing).fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
                interval
                if let timing { relativeLabel(timing) }
            }
        }
    }

    private func scheduleLabel(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold).monospacedDigit())
            .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
    }

    private func dateDescription(from first: Date, through last: Date) -> String {
        let startDay = CalendarDate(date: first, calendar: calendar)
        let endDay = CalendarDate(date: last, calendar: calendar)
        return startDay == endDay ? EquinoxFormatters.fullDate(startDay) : EquinoxFormatters.dateRange(from: startDay, through: endDay)
    }

    private func endpoint(_ label: String, date: Date, offset: String?, showsDate: Bool) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            scheduleLabel(EquinoxFormatters.shortTime(date, timeZone: calendar.timeZone))
                .fixedSize()
            VStack(alignment: .trailing, spacing: EquinoxDesign.spacingMicro) {
                if showsDate {
                    Text(EquinoxFormatters.compactWeekdayDate(CalendarDate(date: date, calendar: calendar)))
                }
                if let offset {
                    Text(verbatim: offset).monospacedDigit()
                }
            }
            .font(.callout)
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

struct EventDetailNotesCard: View {
    let notes: String

    var body: some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
            Text(String(localized: "Notes", bundle: .equinox, comment: "Event detail notes section"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .accessibilityAddTraits(.isHeader)
            EventNotesText(notes: notes)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// TextKit keeps the whole paragraph selectable and exposes each link's native press action.
private struct EventNotesText: NSViewRepresentable {
    let notes: String
    @Environment(\.openURL) private var openURL
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    final class TextView: NSTextView {
        var openLink: OpenURLAction?

        override func clicked(onLink link: Any, at charIndex: Int) {
            if let url = link as? URL { openLink?(url) }
        }
    }

    func makeNSView(context: Context) -> TextView {
        let view = TextView(usingTextLayoutManager: true)
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.isVerticallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.linkTextAttributes = [.foregroundColor: NSColor(EquinoxDesign.ColorToken.actionText),
                                   .underlineStyle: NSUnderlineStyle.single.rawValue]
        return view
    }

    func updateNSView(_ view: TextView, context: Context) {
        view.openLink = openURL
        guard view.string != notes else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = EquinoxDesign.spacingMicro
        let content = NSMutableAttributedString(string: notes, attributes: [
            .font: NSFont.preferredFont(forTextStyle: .body), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ])
        Self.linkDetector?.enumerateMatches(in: notes, range: NSRange(location: 0, length: content.length)) { match, _, _ in
            guard let match, let url = match.url, let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else { return }
            content.addAttribute(.link, value: url, range: match.range)
        }
        view.textStorage?.setAttributedString(content)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, let container = nsView.textContainer,
              let layout = nsView.textLayoutManager, let range = layout.textContentManager?.documentRange else { return nil }
        guard width > 0 else { return .zero }
        let size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        if container.size != size { container.size = size }
        layout.ensureLayout(for: range)
        return CGSize(width: width, height: ceil(layout.usageBoundsForTextContainer.maxY))
    }
}
