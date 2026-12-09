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

    private var computedAgendaHeight: CGFloat {
        guard appState.preferences.showsAgenda else { return 0 }
        return AgendaLayout.agendaHeight(
            maxHeight: appState.layout.panelAgendaMaxHeight,
            heightRatio: appState.preferences.agendaHeightRatio
        )
    }

    private var panelLayoutState: PanelLayoutState {
        PanelLayoutState(
            language: appState.preferences.language,
            showsAgenda: appState.preferences.showsAgenda,
            calendarRowCount: appState.preferences.calendarRowCount,
            agendaHeightRatio: appState.preferences.agendaHeightRatio,
            panelFeedback: appState.panel.panelFeedback,
            accessStatus: appState.events.calendarAccessStatus.rawValue,
            hasCompletedInitialLoad: appState.events.hasCompletedInitialEventLoad,
            overlay: PanelStateOverlayContent.resolve(for: appState),
            hasSelectedCalendars: appState.events.hasSelectedCalendars
        )
    }

    var body: some View {
        panelContent
            .frame(width: metrics.panelWidth)
            .disabled(appState.panel.isModalSheetPresented)
            .accessibilityHidden(appState.panel.isModalSheetPresented)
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
        }
    }

    private var panelContent: some View {
        VStack(spacing: 0) {
            PanelCommandBar(appState: appState, metrics: metrics)
                .padding(.bottom, EquinoxDesign.spacingSM)

            switch appState.panel.panelFeedback {
            case .error(let message):
                EquinoxBanner(
                    message: message,
                    style: .error,
                    dismissButtonSize: metrics.toolbarButtonSize,
                    onDismiss: appState.dismissPanelFeedback
                )
                .padding(.bottom, EquinoxDesign.spacingXS)
            case let .savedToHiddenCalendar(_, title, _):
                EquinoxBanner(
                    message: String(format: String(localized: "Event saved to hidden calendar “%@”.", bundle: .equinox,
                                                   comment: "Saved event is outside the current calendar filter"), title),
                    style: .success,
                    actionTitle: String(localized: "Show in agenda", bundle: .equinox, comment: "Reveal the saved event"),
                    action: { Task { await appState.showSavedEventInAgenda() } },
                    dismissButtonSize: metrics.toolbarButtonSize,
                    onDismiss: appState.dismissPanelFeedback
                )
                .padding(.bottom, EquinoxDesign.spacingXS)
            case nil:
                EmptyView()
            }

            PanelStateOverlay(appState: appState, metrics: metrics)
                .opacity(appState.panel.isModalSheetPresented ? EquinoxDesign.StateOpacity.disabled : 1)
                .padding(.bottom, EquinoxDesign.spacingXS)

            CalendarGridView(appState: appState, metrics: metrics)
                .fixedSize(horizontal: false, vertical: true)

            if appState.preferences.showsAgenda, computedAgendaHeight > 0 {
                AgendaView(
                    appState: appState,
                    metrics: metrics,
                    height: computedAgendaHeight
                )
            }
        }
        .padding(EquinoxDesign.panelPadding)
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
