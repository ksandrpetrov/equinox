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
                        lineWidth: EquinoxDesign.hairlineWidth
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
        }
    }

    private var borderColor: Color {
        if style == .timeline || style == .activeTimeline {
            return .clear
        }
        return isHovered ? EquinoxDesign.ColorToken.interactionHover : EquinoxDesign.ColorToken.hairlineBorder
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

enum AgendaTimelineEmphasis {
    case none
    case next
    case current
}

struct AgendaRelativeTimeLabel: View {
    let text: String
    let emphasis: AgendaTimelineEmphasis

    private var color: Color {
        switch emphasis {
        case .current: EquinoxDesign.ColorToken.presentText
        case .next: EquinoxDesign.ColorToken.actionText
        case .none: EquinoxDesign.ColorToken.textSecondary
        }
    }

    var body: some View {
        Text(text)
            .fontWeight(emphasis == .none ? .regular : .semibold)
            .foregroundStyle(color)
            .monospacedDigit()
            .fixedSize()
    }
}

// MARK: - Banner

enum EquinoxBannerStyle {
    case error
    case warning
    case success
    case info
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
        case .info: "info.circle"
        }
    }

    private var foregroundColor: Color {
        switch style {
        case .error: EquinoxDesign.ColorToken.errorText
        case .warning: EquinoxDesign.ColorToken.warningText
        case .success: EquinoxDesign.ColorToken.successText
        case .info: EquinoxDesign.ColorToken.textSecondary
        }
    }

    private var filledBackgroundColor: Color {
        switch style {
        case .error: EquinoxDesign.ColorToken.semanticRed.opacity(EquinoxDesign.StateOpacity.badgeTint)
        case .warning: EquinoxDesign.ColorToken.semanticOrange.opacity(EquinoxDesign.StateOpacity.badgeTint)
        case .success: EquinoxDesign.ColorToken.successText.opacity(EquinoxDesign.StateOpacity.badgeTint)
        case .info: Color.secondary.opacity(EquinoxDesign.StateOpacity.badgeTint)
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

struct CalendarAccessNotice: View {
    let appState: AppState

    private var status: CalendarAccessStatus { appState.events.calendarAccessStatus }

    var body: some View {
        let presentation = presentation
        HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
            Image(systemName: presentation.symbol)
                .font(.title3)
                .foregroundStyle(presentation.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
                    Text(presentation.title)
                        .font(.headline)
                        .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)

                if status == .notDetermined {
                    HStack(spacing: EquinoxDesign.spacingSM) {
                        Button(String(localized: "Continue", bundle: .equinox, comment: "Open the macOS calendar permission request")) {
                            appState.requestCalendarAccessIfNeeded()
                        }
                        .buttonStyle(EquinoxButtonStyle(variant: .prominent))
                        .fixedSize()
                        .accessibilityHint(requestExplanation)
                        Text(requestExplanation)
                            .font(.subheadline)
                            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Button(String(localized: "Open System Settings", bundle: .equinox, comment: "")) {
                        appState.openCalendarPrivacySettings()
                    }
                    .buttonStyle(EquinoxButtonStyle())
                    .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    private var presentation: (title: String, symbol: String, color: Color) {
        switch status {
        case .notDetermined:
            (String(localized: "Calendar Access", bundle: .equinox, comment: "Calendar permission title"),
             "calendar", EquinoxDesign.ColorToken.actionText)
        case .authorized:
            (status.localizedLabel, "checkmark.circle.fill", EquinoxDesign.ColorToken.successText)
        case .denied:
            (String(localized: "Calendar Events Unavailable", bundle: .equinox, comment: "Full calendar access is missing"),
             "calendar.badge.exclamationmark", EquinoxDesign.ColorToken.warningText)
        case .restricted:
            (String(localized: "Calendar Access Is Restricted", bundle: .equinox, comment: "System policy blocks calendar access"),
             "lock.fill", EquinoxDesign.ColorToken.warningText)
        }
    }

    private var message: String {
        switch status {
        case .notDetermined, .authorized:
            String(localized: "Equinox reads your calendars to show events and lets you create and delete events when you choose.",
                   bundle: .equinox, comment: "How Equinox uses calendar access")
        case .denied:
            String(localized: "Enable Full Access for Equinox in System Settings.", bundle: .equinox, comment: "Calendar privacy guidance")
        case .restricted:
            String(localized: "Access is restricted by system policy and cannot be requested here.", bundle: .equinox, comment: "Calendar privacy guidance")
        }
    }

    private var requestExplanation: String {
        String(localized: "macOS will ask you to grant Full Access.", bundle: .equinox, comment: "What happens after Continue")
    }
}

// MARK: - Join button

struct EquinoxJoinButton: View {
    let url: URL
    var variant: Variant = .full
    var metrics: SizeMetrics? = nil
    var isProminent = true
    let action: () -> Void

    enum Variant {
        case full
        case compact
    }

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            switch variant {
            case .full:
                fullLabel
            case .compact:
                compactLabel
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion), value: isHovered)
        .help(helpText)
        .accessibilityLabel(String(localized: "Join Meeting", bundle: .equinox, comment: ""))
        .accessibilityHint(JoinURLPresentation.meetingDisplayName(for: url))
    }

    private var fullLabel: some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            Image(systemName: JoinURLPresentation.meetingSystemImage(for: url))
                .font(.title3.weight(.semibold))
                .frame(width: EquinoxDesign.ControlWidth.metadataIcon, height: EquinoxDesign.ControlWidth.metadataIcon)

            VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                Text(String(localized: "Join Meeting", bundle: .equinox, comment: ""))
                    .font(.headline)
                Text(JoinURLPresentation.meetingDisplayName(for: url))
                    .font(.subheadline)
            }

            Spacer(minLength: 0)

            Image(systemName: "arrow.up.right")
                .font(.caption.weight(.bold))
        }
        .foregroundStyle(isProminent ? EquinoxDesign.onAccentForeground : Color.primary)
        .padding(.horizontal, EquinoxDesign.spacingSM)
        .padding(.vertical, EquinoxDesign.spacingSM)
        .background { joinBackground }
        .contentShape(Rectangle())
    }

    private var compactLabel: some View {
        Image(systemName: JoinURLPresentation.meetingSystemImage(for: url))
            .font(.caption.weight(.semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(isProminent ? EquinoxDesign.onAccentForeground : Color.primary)
            .frame(width: metrics?.toolbarButtonSize ?? EquinoxDesign.toolbarButtonSize,
                   height: metrics?.toolbarButtonSize ?? EquinoxDesign.toolbarButtonSize)
            .background { joinBackground }
    }

    private var joinBackground: some View {
        RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous)
            .fill(joinBackgroundColor)
    }

    private var joinBackgroundColor: Color {
        if !isProminent {
            return isHovered
                ? EquinoxDesign.ColorToken.interactionHover
                : EquinoxDesign.ColorToken.interactionRest
        }
        return isHovered
            ? EquinoxDesign.ColorToken.accentStrong
            : EquinoxDesign.ColorToken.accent
    }

    private var helpText: String {
        "\(String(localized: "Join Meeting", bundle: .equinox, comment: "")) — \(JoinURLPresentation.meetingDisplayName(for: url))"
    }
}
