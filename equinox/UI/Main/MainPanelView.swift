import SwiftUI

struct MainPanelView: View {
    @Bindable var appState: AppState
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var metrics: SizeMetrics {
        SizeMetrics.metrics(for: SizePreference(rawValue: appState.preferences.sizePreference) ?? .medium)
    }
    private var backgroundStyle: BackgroundStyle {
        BackgroundStyle(rawValue: appState.preferences.backgroundStyle) ?? .glass
    }

    private var calendarInteractionBlocked: Bool {
        if appState.panel.isNewEventSheetPresented { return true }
        guard let detail = appState.panel.eventInDetailDrawer else { return false }
        return appState.events.isDeleting(detail)
    }

    private var computedAgendaHeight: CGFloat {
        guard appState.preferences.showsAgenda else { return 0 }
        return AgendaLayout.agendaHeight(
            maxHeight: appState.layout.panelAgendaMaxHeight,
            heightRatio: appState.preferences.agendaHeightRatio
        )
    }

    private var calendarFeedback: PanelFeedback? {
        let feedback = appState.panel.panelFeedback
        if case let .deletionFailed(target, _) = feedback, appState.panel.eventInDetailDrawer?.deletionTarget == target {
            return nil
        }
        return feedback
    }

    private var panelLayoutState: PanelLayoutState {
        PanelLayoutState(
            language: appState.preferences.language,
            showsAgenda: appState.preferences.showsAgenda,
            calendarRowCount: appState.preferences.calendarRowCount,
            agendaHeightRatio: appState.preferences.agendaHeightRatio,
            panelFeedback: calendarFeedback,
            accessStatus: appState.events.calendarAccessStatus.rawValue,
            hasCompletedInitialLoad: appState.events.hasCompletedInitialEventLoad,
            overlay: PanelStateOverlayContent.resolve(for: appState),
            hasSelectedCalendars: appState.events.hasSelectedCalendars
        )
    }

    var body: some View {
        panelContent
            .frame(width: metrics.panelWidth)
            .disabled(calendarInteractionBlocked)
            .accessibilityHidden(calendarInteractionBlocked)
            .padding(.leading, appState.panel.isModalSheetPresented ? metrics.sheetWidth : 0)
            .overlay(alignment: .leading) {
                if appState.panel.isModalSheetPresented {
                    eventDrawer
                        .frame(width: metrics.sheetWidth)
                        .frame(maxHeight: .infinity)
                        .background(alignment: .trailing) {
                            Rectangle()
                                .fill(EquinoxDesign.ColorToken.separator)
                                .frame(width: EquinoxDesign.hairlineWidth)
                        }
                }
            }
            .panelBackground(style: backgroundStyle, reduceTransparency: reduceTransparency)
            .environment(\.locale, EquinoxFormatters.appLocale)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            .onChange(of: panelLayoutState) { _, _ in
                appState.layout.invalidatePanelSize()
            }
            .onChange(of: appState.panel.isModalSheetPresented) { _, isPresented in
                appState.layout.invalidatePanelSize()
                if !isPresented {
                    appState.panel.onModalSheetDismissed?()
                }
            }
    }

    @ViewBuilder
    private var eventDrawer: some View {
        if appState.panel.isNewEventSheetPresented {
            NewEventSheet(appState: appState, metrics: metrics)
        } else if let event = appState.panel.eventInDetailDrawer {
            EventDetailView(appState: appState, event: event, metrics: metrics)
                .id(EventDetailIdentity(event))
        }
    }

    private var panelContent: some View {
        @Bindable var panel = appState.panel
        return VStack(spacing: 0) {
            PanelCommandBar(appState: appState, metrics: metrics, showsDateNavigator: $panel.showsDateNavigator)
                .padding(.bottom, EquinoxDesign.spacingSM)

            CalendarGridView(appState: appState, metrics: metrics)
                .fixedSize(horizontal: false, vertical: true)

            switch calendarFeedback {
            case .error(let message), .deletionFailed(_, let message):
                EquinoxBanner(
                    message: message.text,
                    style: .error,
                    dismissButtonSize: metrics.toolbarButtonSize,
                    onDismiss: appState.dismissPanelFeedback
                )
                .padding(.top, EquinoxDesign.sectionSpacing)
            case let .savedToHiddenCalendar(_, title, _):
                EquinoxBanner(
                    message: String(format: String(localized: "Event saved to hidden calendar “%@”.", bundle: .equinox,
                                                   comment: "Saved event is outside the current calendar filter"), title),
                    style: .success,
                    actionTitle: String(localized: "Show Calendar", bundle: .equinox, comment: "Show all events from this calendar in Equinox"),
                    action: { Task { await appState.showSavedEventInAgenda() } },
                    dismissButtonSize: metrics.toolbarButtonSize,
                    onDismiss: appState.dismissPanelFeedback
                )
                .padding(.top, EquinoxDesign.sectionSpacing)
            case nil:
                EmptyView()
            }

            PanelStateOverlay(appState: appState)
                .opacity(calendarInteractionBlocked ? EquinoxDesign.StateOpacity.disabled : 1)

            if appState.preferences.showsAgenda, computedAgendaHeight > 0 {
                AgendaView(
                    appState: appState,
                    metrics: metrics,
                    height: computedAgendaHeight
                )
            }
        }
        .padding(EquinoxDesign.panelPadding)
        .onKeyPress(phases: .down, action: handlePanelShortcut)
    }

    private func handlePanelShortcut(_ press: KeyPress) -> KeyPress.Result {
        let modifiers = press.shortcutModifiers
        guard !appState.panel.showsDateNavigator, !calendarInteractionBlocked else { return .ignored }
        // A non-Latin layout can use different characters for typing and for Mac commands on the same key.
        let event = NSApp.currentEvent
        let commandCharacter = event?.type == .keyDown ? event?.characters(byApplyingModifiers: .command)?.lowercased() : nil
        func matches(_ key: String) -> Bool { press.characters.lowercased() == key || commandCharacter == key }
        if modifiers.isEmpty, matches("p") {
            appState.togglePinnedState()
            return .handled
        }
        guard modifiers.isEmpty || modifiers == [.command, .shift], matches("t") else { return .ignored }
        if modifiers.isEmpty {
            appState.goToToday()
        } else {
            appState.panel.showsDateNavigator = true
        }
        return .handled
    }

}

/// Keep the confirmation across day slots, and dismiss it when its deletion target changes.
private enum EventDetailIdentity: Hashable {
    case writable(EventDeletionTarget)
    case readOnly(calendar: String, row: String)

    init(_ event: DayEvent) {
        if let target = event.deletionTarget {
            self = .writable(target)
        } else {
            self = .readOnly(calendar: event.calendarIdentifier, row: event.id)
        }
    }
}

private struct PanelLayoutState: Equatable {
    let language: AppLanguage
    let showsAgenda: Bool
    let calendarRowCount: Int
    let agendaHeightRatio: Double
    let panelFeedback: PanelFeedback?
    let accessStatus: Int
    let hasCompletedInitialLoad: Bool
    let overlay: PanelStateOverlayContent
    let hasSelectedCalendars: Bool
}
