import SwiftUI

// MARK: - Button styles

enum EquinoxButtonVariant {
    case prominent
    case bordered
    case plain
}

enum EquinoxButtonSize {
    case regular
    case small
}

/// Keep the shared variants while delegating interaction, focus and rendering to macOS.
struct EquinoxButtonStyle: PrimitiveButtonStyle {
    var variant: EquinoxButtonVariant = .bordered
    var size: EquinoxButtonSize = .regular

    func makeBody(configuration: Configuration) -> some View {
        styledButton(configuration)
            .controlSize(size == .small ? .small : .regular)
    }

    @ViewBuilder
    private func styledButton(_ configuration: Configuration) -> some View {
        switch variant {
        case .prominent:
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                .buttonStyle(.borderedProminent)
        case .bordered:
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                .buttonStyle(.bordered)
        case .plain:
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                .buttonStyle(.borderless)
        }
    }
}

// MARK: - Card modifier

enum EquinoxCardStyle {
    case subtle
    case timeline
    case activeTimeline
    case selectedTimeline
}

struct EquinoxCardModifier: ViewModifier {
    var style: EquinoxCardStyle = .subtle
    var cornerRadius: CGFloat = EquinoxDesign.cardRadius
    var isHovered: Bool = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fillColor)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        borderColor,
                        lineWidth: style == .selectedTimeline ? EquinoxDesign.selectionStrokeWidth : EquinoxDesign.hairlineWidth
                    )
            }
    }

    private var fillColor: Color {
        switch style {
        case .subtle:
            EquinoxDesign.ColorToken.interactionSubtle
        case .timeline:
            isHovered ? EquinoxDesign.ColorToken.interactionHover : .clear
        case .activeTimeline:
            EquinoxDesign.ColorToken.present.opacity(
                isHovered ? EquinoxDesign.StateOpacity.badgeTint : EquinoxDesign.StateOpacity.currentEventBackground
            )
        case .selectedTimeline:
            EquinoxDesign.ColorToken.actionTint
        }
    }

    private var borderColor: Color {
        switch style {
        case .timeline, .activeTimeline: .clear
        case .selectedTimeline: EquinoxDesign.ColorToken.actionText
        case .subtle: isHovered ? EquinoxDesign.ColorToken.interactionHover : EquinoxDesign.ColorToken.hairlineBorder
        }
    }
}

extension View {
    func equinoxCard(
        style: EquinoxCardStyle = .subtle,
        cornerRadius: CGFloat = EquinoxDesign.cardRadius,
        isHovered: Bool = false
    ) -> some View {
        modifier(EquinoxCardModifier(style: style, cornerRadius: cornerRadius, isHovered: isHovered))
    }
}

// MARK: - Agenda time

struct EventRelativeTimeLabel: View {
    let text: String
    let isCurrent: Bool

    var body: some View {
        Text(text)
            .fontWeight(.semibold)
            .foregroundStyle(isCurrent ? EquinoxDesign.ColorToken.presentText : EquinoxDesign.ColorToken.actionText)
            .monospacedDigit()
            .fixedSize()
    }
}

// MARK: - Banner

enum EquinoxBannerStyle {
    case error
    case warning
    case success
}

enum EquinoxBannerPresentation {
    case filled
    case card
}

struct EquinoxBanner: View {
    let message: String
    var style: EquinoxBannerStyle = .error
    var presentation: EquinoxBannerPresentation = .card
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var dismissButtonSize: CGFloat = EquinoxDesign.toolbarButtonSize
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
            Image(systemName: iconName)
                .font(.body.weight(.medium))
                .foregroundStyle(foregroundColor)
                .accessibilityHidden(true)
            if let actionTitle, let action {
                let button = Button(actionTitle, action: action)
                    .buttonStyle(EquinoxButtonStyle(variant: .bordered, size: .small))
                    .fixedSize()
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                        messageText
                        button
                    }
                    VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
                        messageText
                        button
                    }
                }
            } else {
                messageText
            }
            if let onDismiss {
                PanelIconButton(
                    symbol: "xmark",
                    help: String(localized: "Dismiss", bundle: .equinox, comment: "Dismiss panel feedback"),
                    buttonSize: dismissButtonSize,
                    action: onDismiss
                )
                .padding(.vertical, -EquinoxDesign.spacingXS)
            }
        }
        .padding(.horizontal, EquinoxDesign.spacingMD)
        .padding(.vertical, EquinoxDesign.spacingSM)
        .background {
            if presentation == .filled {
                RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM, style: .continuous)
                    .fill(filledBackgroundColor)
            }
        }
        .modifier(CardPresentationModifier(presentation: presentation))
    }

    private var messageText: some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var iconName: String {
        switch style {
        case .error: "exclamationmark.triangle.fill"
        case .warning: "exclamationmark.triangle"
        case .success: "checkmark.circle.fill"
        }
    }

    private var foregroundColor: Color {
        switch style {
        case .error: EquinoxDesign.ColorToken.errorText
        case .warning: EquinoxDesign.ColorToken.warningText
        case .success: EquinoxDesign.ColorToken.successText
        }
    }

    private var filledBackgroundColor: Color {
        switch style {
        case .error: EquinoxDesign.ColorToken.semanticRed.opacity(EquinoxDesign.StateOpacity.badgeTint)
        case .warning: EquinoxDesign.ColorToken.semanticOrange.opacity(EquinoxDesign.StateOpacity.badgeTint)
        case .success: EquinoxDesign.ColorToken.successText.opacity(EquinoxDesign.StateOpacity.badgeTint)
        }
    }
}

private struct CardPresentationModifier: ViewModifier {
    let presentation: EquinoxBannerPresentation

    func body(content: Content) -> some View {
        if presentation == .card {
            content.equinoxCard(style: .subtle, cornerRadius: EquinoxDesign.radiusSM)
        } else {
            content
        }
    }
}

// MARK: - Calendar access

struct CalendarNotice<Content: View>: View {
    let symbol: String
    var color: Color = EquinoxDesign.ColorToken.textSecondary
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(color)
                .frame(width: EquinoxDesign.spacingLG)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS, content: content)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CalendarNoticeActionRow<Description: View, Action: View>: View {
    @ViewBuilder let description: () -> Description
    @ViewBuilder let action: () -> Action

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                description().fixedSize()
                Spacer(minLength: 0)
                action().fixedSize()
            }
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
                description().fixedSize(horizontal: false, vertical: true)
                action()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ExternalLinkLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: EquinoxDesign.spacingXS) {
            Text(title)
            Image(systemName: "arrow.up.right")
                .font(.subheadline.weight(.medium))
                .accessibilityHidden(true)
        }
        .foregroundStyle(EquinoxDesign.ColorToken.actionText)
        .padding(.vertical, EquinoxDesign.spacingXS)
        .contentShape(Rectangle())
    }
}

struct OpenCalendarLink: View {
    var body: some View {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            Link(destination: appURL) {
                ExternalLinkLabel(title: String(localized: "Open Calendar", bundle: .equinox, comment: "Open Apple's Calendar app"))
            }
            .buttonStyle(.plain)
        }
    }
}

struct CalendarAccessNotice: View {
    let appState: AppState
    var layout: Layout = .inline

    enum Layout {
        case inline
        case draft
        case unavailable
    }

    private var status: CalendarAccessStatus { appState.events.calendarAccessStatus }

    var body: some View {
        Group {
            switch layout {
            case .unavailable:
                ContentUnavailableView {
                    Label {
                        Text(presentation.title)
                            .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
                    } icon: {
                        Image(systemName: presentation.symbol)
                            .foregroundStyle(presentation.color)
                            .accessibilityHidden(true)
                    }
                    .accessibilityAddTraits(.isHeader)
                } description: {
                    VStack(spacing: EquinoxDesign.spacingXS) {
                        message
                        if status == .notDetermined { requestExplanation }
                    }
                } actions: {
                    CalendarAccessButton(appState: appState, alignment: .center)
                }
            case .draft where status == .notDetermined:
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
                    Text(String(localized: "macOS will ask for Full Access to your calendars to save this event.",
                                bundle: .equinox, comment: "Calendar permission in the new event form"))
                        .font(.callout)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    CalendarAccessButton(appState: appState)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .inline, .draft:
                CalendarNotice(symbol: presentation.symbol, color: presentation.color) {
                    Text(presentation.title)
                        .font(.headline)
                        .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    message
                    if status == .notDetermined {
                        CalendarNoticeActionRow {
                            requestExplanation
                        } action: {
                            CalendarAccessButton(appState: appState)
                        }
                    } else if status != .restricted {
                        CalendarAccessButton(appState: appState)
                            .padding(.top, EquinoxDesign.spacingXS)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var message: some View {
        Text(Self.message(for: status))
            .font(layout == .draft ? .callout : .body)
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var requestExplanation: some View {
        Text(CalendarAccessButton.requestExplanation)
            .font(.callout)
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var presentation: (title: String, symbol: String, color: Color) {
        switch status {
        case .notDetermined:
            (String(localized: "Calendar Access", bundle: .equinox, comment: "Calendar permission title"),
             "calendar", EquinoxDesign.ColorToken.actionText)
        case .authorized:
            (String(localized: "Full Calendar Access", bundle: .equinox, comment: "Full access granted for calendar events"),
             "checkmark.circle.fill", EquinoxDesign.ColorToken.successText)
        case .writeOnly:
            (status.localizedLabel, "calendar", EquinoxDesign.ColorToken.warningText)
        case .denied:
            (String(localized: "Calendar Events Unavailable", bundle: .equinox, comment: "Full calendar access is missing"),
             "calendar.badge.exclamationmark", EquinoxDesign.ColorToken.warningText)
        case .restricted:
            (String(localized: "Calendar Access Is Restricted", bundle: .equinox, comment: "System policy blocks calendar access"),
             "lock.fill", EquinoxDesign.ColorToken.warningText)
        }
    }

    private static func message(for status: CalendarAccessStatus) -> String {
        switch status {
        case .notDetermined, .authorized:
            String(localized: "Equinox reads your calendars to show events and lets you create and delete events when you choose.",
                   bundle: .equinox, comment: "How Equinox uses calendar access")
        case .denied:
            String(localized: "Enable Full Access for Equinox in System Settings.", bundle: .equinox, comment: "Calendar privacy guidance")
        case .writeOnly:
            String(localized: "To see your schedule and choose a calendar for new events, allow Full Access.",
                   bundle: .equinox, comment: "Why Add Events Only is insufficient")
        case .restricted:
            String(localized: "If you need access, contact the person who manages restrictions on this Mac.",
                   bundle: .equinox, comment: "Calendar access is restricted by system policy")
        }
    }
}

struct CalendarAccessButton: View {
    let appState: AppState
    var alignment: HorizontalAlignment = .leading

    static var requestExplanation: String {
        String(localized: "macOS will ask you to grant Full Access.", bundle: .equinox, comment: "What happens after Continue")
    }

    var body: some View {
        switch appState.events.calendarAccessStatus {
        case .notDetermined:
            requestButton(String(localized: "Continue", bundle: .equinox, comment: "Open the macOS calendar permission request"))
                .accessibilityHint(Self.requestExplanation)
        case .writeOnly:
            let request = requestButton(String(localized: "Request Full Access", bundle: .equinox, comment: "Upgrade calendar access"))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: EquinoxDesign.spacingMD) {
                    request
                    systemSettingsButton.fixedSize()
                }
                VStack(alignment: alignment, spacing: EquinoxDesign.spacingXS) {
                    request
                    systemSettingsButton
                }
            }
        case .authorized, .denied:
            systemSettingsButton
        case .restricted:
            EmptyView()
        }
    }

    private func requestButton(_ title: String) -> some View {
        Button(title) { appState.requestCalendarAccessIfNeeded() }
            .buttonStyle(EquinoxButtonStyle())
            .fixedSize()
    }

    private var systemSettingsButton: some View {
        let title = String(localized: "Open System Settings", bundle: .equinox, comment: "")
        return Button {
            appState.openCalendarPrivacySettings()
        } label: {
            ExternalLinkLabel(title: title)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct CalendarListPlaceholder<EmptyState: View>: View {
    let appState: AppState
    @ViewBuilder let emptyState: () -> EmptyState

    var body: some View {
        let events = appState.events
        if events.calendarEntries.isEmpty, let error = events.lastFetchError {
            EquinoxBanner(
                message: error.text, style: .warning,
                actionTitle: String(localized: "Retry", bundle: .equinox, comment: ""),
                action: appState.retryFetchEvents
            )
        } else if events.calendarEntries.isEmpty && (events.isFetchingEvents || !events.hasCompletedInitialEventLoad) {
            HStack(spacing: EquinoxDesign.spacingSM) {
                ProgressView().controlSize(.small)
                Text(String(localized: "Loading calendars", bundle: .equinox, comment: "Calendar list loading state"))
                    .font(.callout)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .padding(.vertical, EquinoxDesign.spacingSM)
        } else {
            emptyState()
        }
    }
}

// MARK: - Join button

struct EquinoxJoinButton: View {
    enum Variant {
        case full
        case compact(isNextMeeting: Bool, showsDetails: Bool)
    }

    let url: URL
    let accessibilityTitle: String
    let metrics: SizeMetrics
    var variant: Variant = .full
    let isUrgent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            switch variant {
            case .full:
                fullLabel
            case .compact(let isNextMeeting, _):
                compactLabel(isNextMeeting: isNextMeeting)
            }
        }
        .buttonStyle(PanelButtonStyle(isProminent: highlightsAction))
        .help("\(accessibilityTitle) · \(provider)")
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(provider)
    }

    private var provider: String { JoinURLPresentation.meetingDisplayName(for: url) }

    private var highlightsAction: Bool {
        switch variant {
        case .full: isUrgent
        // The open inspector already has the primary action. Keep the row's label and width stable.
        case .compact(let isNextMeeting, let showsDetails): isNextMeeting && isUrgent && !showsDetails
        }
    }

    private var fullLabel: some View {
        let title = Text(String(localized: "Join Meeting", bundle: .equinox, comment: ""))
            .font(.body.weight(.semibold))
        let service = Text(verbatim: provider)
            .font(.callout)
            .foregroundStyle(isUrgent ? EquinoxDesign.onAccentForeground : EquinoxDesign.ColorToken.textSecondary)
        return HStack(spacing: EquinoxDesign.spacingSM) {
            Image(systemName: JoinURLPresentation.meetingSystemImage(for: url))
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    service.fixedSize()
                }
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                    title
                    service
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "arrow.up.right")
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(isUrgent ? EquinoxDesign.onAccentForeground : EquinoxDesign.ColorToken.textPrimary)
        .padding(.horizontal, EquinoxDesign.spacingMD)
        .padding(.vertical, EquinoxDesign.spacingXS)
        .frame(maxWidth: .infinity, minHeight: metrics.meetingActionHeight)
        .background {
            if !isUrgent {
                RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM, style: .continuous)
                    .fill(EquinoxDesign.ColorToken.interactionRest)
            }
        }
        .contentShape(Rectangle())
    }

    private func compactLabel(isNextMeeting: Bool) -> some View {
        Group {
            if isNextMeeting && isUrgent {
                Text(String(localized: "Join", bundle: .equinox, comment: "Short button to enter the next online meeting"))
                    .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize).weight(.semibold))
                    .foregroundStyle(highlightsAction ? EquinoxDesign.onAccentForeground : EquinoxDesign.ColorToken.actionText)
                    .fixedSize()
                    .padding(.horizontal, EquinoxDesign.spacingSM)
            } else {
                Image(systemName: JoinURLPresentation.meetingSystemImage(for: url))
                    .font(EquinoxDesign.panelIconFont(isSelected: false))
                    .foregroundStyle(isUrgent ? EquinoxDesign.ColorToken.actionText : EquinoxDesign.ColorToken.textSecondary)
            }
        }
        .frame(minWidth: metrics.toolbarButtonSize, minHeight: metrics.toolbarButtonSize)
        .contentShape(Rectangle())
    }
}
