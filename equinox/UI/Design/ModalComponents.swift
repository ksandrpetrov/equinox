import SwiftUI

// Shared event drawer and confirmation components.

enum ModalBannerStyle {
    case error
    case warning
}

struct EventDeletionConfirmation: View {
    let event: DayEvent
    let calendar: Calendar
    var calendarTitleWithSource: String?
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ModalConfirmDialog(
            title: Self.title(isRecurring: event.isRecurring),
            confirmTitle: String(localized: "Delete", bundle: .equinox, comment: ""),
            onConfirm: onConfirm, onCancel: onCancel
        ) {
            VStack(spacing: EquinoxDesign.spacingXS) {
                Text(verbatim: event.title)
                    .font(.body.weight(.medium))
                    .lineLimit(4)
                    .help(event.title)
                    .accessibilityLabel(event.title)
                Text(verbatim: EquinoxFormatters.eventInterval(for: event, calendar: calendar, splitOvernight: true))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                let calendarTitle = calendarTitleWithSource ?? event.calendarTitle
                if !calendarTitle.isEmpty {
                    EventDetailCalendarLabel(title: calendarTitle, color: event.swiftUIColor)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(calendarTitle)
                }
            }
        }
    }

    nonisolated static func title(isRecurring: Bool) -> String {
        if isRecurring {
            return String(
                localized: "Delete this occurrence?",
                bundle: .equinox, comment: "Recurring event occurrence deletion confirmation title"
            )
        }
        return String(localized: "Delete event?", bundle: .equinox, comment: "Delete event confirmation title")
    }
}

struct ModalErrorBanner: View {
    let message: String
    var style: ModalBannerStyle = .error

    var body: some View {
        EquinoxBanner(
            message: message,
            style: equinoxStyle,
            presentation: .filled
        )
    }

    private var equinoxStyle: EquinoxBannerStyle {
        switch style {
        case .error: .error
        case .warning: .warning
        }
    }
}

struct EventDrawerScaffold<Content: View>: View {
    let title: String
    let metrics: SizeMetrics
    var confirmTitle: String?
    var confirmDisabled = false
    var isConfirming = false
    var isDestructiveInProgress = false
    var isCancelShortcutEnabled = true
    var cancelLabel = String(localized: "Close event panel", bundle: .equinox, comment: "Close only the event drawer, keeping the calendar open")
    let onCancel: () -> Void
    var onCollapse: (() -> Void)?
    var onConfirm: (() -> Void)?
    var onDestructive: (() -> Void)?
    @ViewBuilder let content: () -> Content

    private var isBusy: Bool { isConfirming || isDestructiveInProgress }
    private var collapseHelp: String {
        onCollapse == nil ? cancelLabel :
            String(localized: "Collapse the form and keep the draft until you quit Equinox.",
                   bundle: .equinox, comment: "The draft stays in memory while Equinox is running")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: EquinoxDesign.spacingSM) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                    .frame(minHeight: metrics.toolbarButtonSize)
                Spacer(minLength: 0)
                if let onDestructive {
                    if isDestructiveInProgress {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: metrics.toolbarButtonSize, height: metrics.toolbarButtonSize)
                    } else {
                        PanelIconButton(
                            symbol: "trash",
                            help: String(localized: "Delete event…", bundle: .equinox, comment: "Open the event deletion confirmation"),
                            buttonSize: metrics.toolbarButtonSize,
                            action: onDestructive
                        )
                        .disabled(isBusy)
                    }
                }
                Button(action: onCancel) {
                    HStack(spacing: 0) {
                        if onCollapse != nil {
                            Text(String(localized: "Discard", bundle: .equinox, comment: "Close a draft without keeping it"))
                                .font(.callout)
                                .padding(.leading, EquinoxDesign.spacingSM)
                        }
                        panelIconLabel(symbol: "xmark", buttonSize: metrics.toolbarButtonSize)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PanelButtonStyle())
                .accessibilityLabel(cancelLabel)
                .help(cancelLabel)
                .disabled(isBusy)
                .keyboardShortcut(isCancelShortcutEnabled && onCollapse == nil ? .cancelAction : nil)
            }
            .padding(.leading, ModalDesign.contentPadding)
            .padding(.trailing, EquinoxDesign.panelPadding)
            .padding(.vertical, EquinoxDesign.spacingSM)
            Divider()
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if onConfirm != nil || onCollapse != nil {
                Divider()
                HStack(spacing: EquinoxDesign.spacingSM) {
                    Spacer()
                    if isConfirming && onConfirm != nil {
                        ProgressView().controlSize(.small)
                    }
                    if let onCollapse {
                        Button(String(localized: "Keep Draft", bundle: .equinox, comment: "Collapse the new event form"), action: onCollapse)
                            .buttonStyle(.bordered)
                            .disabled(isBusy)
                            .help(collapseHelp)
                            .accessibilityHint(collapseHelp)
                            .keyboardShortcut(isCancelShortcutEnabled ? .cancelAction : nil)
                    }
                    if let confirmTitle, let onConfirm {
                        Button(confirmTitle, action: onConfirm)
                            .buttonStyle(EquinoxButtonStyle(variant: .prominent))
                            .disabled(confirmDisabled || isBusy)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(.horizontal, ModalDesign.contentPadding)
                .padding(.vertical, EquinoxDesign.panelPadding)
            }
        }
        .frame(width: metrics.sheetWidth)
        .overlay(alignment: .trailing) {
            let diameter = metrics.toolbarButtonSize - EquinoxDesign.spacingXS
            Button(action: onCollapse ?? onCancel) {
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .frame(width: diameter, height: diameter)
                    .background(EquinoxDesign.ColorToken.surfaceRaised, in: Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(EquinoxDesign.ColorToken.hairlineBorder, lineWidth: EquinoxDesign.hairlineWidth)
                    }
                    .frame(width: metrics.toolbarButtonSize, height: metrics.toolbarButtonSize * 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .focusable(false)
            .accessibilityHidden(true)
            .help(collapseHelp)
            .offset(x: metrics.toolbarButtonSize / 2)
        }
    }
}

struct ModalConfirmDialog<Details: View>: View {
    let title: String
    let confirmTitle: String
    var isConfirming = false
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let details: () -> Details

    var body: some View {
        VStack(spacing: ModalDesign.sectionSpacing) {
            VStack(spacing: EquinoxDesign.spacingSM) {
                Image("AppLogo", bundle: .equinoxResources)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: ModalDesign.confirmIconSize, height: ModalDesign.confirmIconSize)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                details()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)

            HStack(spacing: EquinoxDesign.spacingSM) {
                Button(role: .cancel, action: onCancel) {
                    Text(String(localized: "Cancel", bundle: .equinox, comment: "Cancel a confirmation"))
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.cancelAction)
                Button(role: .destructive, action: onConfirm) {
                    Text(confirmTitle)
                        .frame(maxWidth: .infinity)
                        .opacity(isConfirming ? 0 : 1)
                        .overlay {
                            if isConfirming { ProgressView().controlSize(.small) }
                        }
                }
                .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(ModalDesign.contentPadding)
        .disabled(isConfirming)
        .interactiveDismissDisabled(isConfirming)
        .frame(width: ModalDesign.confirmWidth)
        .presentationSizing(.fitted)
    }
}

extension View {
    func equinoxSheetPresentation(style: BackgroundStyle) -> some View {
        presentationBackground {
            EquinoxSurface(style: style, cornerRadius: 0, showsBorder: false)
        }
    }
}
