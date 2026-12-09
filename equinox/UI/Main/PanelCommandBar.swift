import SwiftUI

struct PanelCommandBar: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics

    private var showsMonthProgress: Bool {
        guard appState.events.calendarAccessStatus.isAuthorized,
              appState.events.shouldShowLoadingIndicator else { return false }
        guard appState.preferences.showsAgenda, appState.layout.panelAgendaMaxHeight > 0,
              !appState.events.hasCompletedInitialEventLoad else { return true }
        return AgendaContentState.resolve(for: appState, hasVisibleEvents: false) != .loading
    }

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingSM) {
            HStack(spacing: EquinoxDesign.spacingXS) {
                HStack(spacing: EquinoxDesign.spacingMicro) {
                    monthMenu
                        .accessibilityAddTraits(.isHeader)
                    yearMenu.fixedSize()
                }
                .padding(.trailing, EquinoxDesign.spacingLG)
                .overlay(alignment: .trailing) {
                    if showsMonthProgress {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(String(localized: "Loading events", bundle: .equinox, comment: ""))
                    }
                }
                .layoutPriority(1)

                if appState.isPinned {
                    dragHandle
                } else {
                    Spacer(minLength: EquinoxDesign.spacingSM)
                }

                PanelIconButton(
                    symbol: appState.isPinned ? "pin.fill" : "pin",
                    help: appState.isPinned
                        ? String(localized: "Unpin Equinox   P", bundle: .equinox, comment: "Pin button help when pinned")
                        : String(localized: "Pin Equinox   P", bundle: .equinox, comment: ""),
                    accessibilityLabel: appState.isPinned
                        ? String(localized: "Unpin Equinox", bundle: .equinox, comment: "")
                        : String(localized: "Pin Equinox", bundle: .equinox, comment: ""),
                    isSelected: appState.isPinned,
                    buttonSize: metrics.toolbarButtonSize
                ) {
                    appState.togglePinnedState()
                }
                .sensoryFeedback(.selection, trigger: appState.isPinned)
                .keyboardShortcut("p", modifiers: [])

                PanelIconMenuButton(
                    symbol: "ellipsis",
                    help: String(localized: "More actions", bundle: .equinox, comment: ""),
                    accessibilityLabel: String(localized: "More actions", bundle: .equinox, comment: ""),
                    buttonSize: metrics.toolbarButtonSize
                ) {
                    Button(String(localized: "Go to Today", bundle: .equinox, comment: "")) {
                        appState.goToToday()
                    }
                    .keyboardShortcut("t", modifiers: [])
                    Divider()
                    Toggle(
                        String(localized: "Show agenda", bundle: .equinox, comment: "Agenda visibility setting"),
                        isOn: showsAgendaBinding
                    )
                    Button(String(localized: "Choose Calendars…", bundle: .equinox, comment: "Open Equinox calendar visibility settings")) {
                        SettingsActivationHandler.openSettings(appState: appState, initialTab: .calendars)
                    }
                    Divider()
                    Button(String(localized: "Preferences", bundle: .equinox, comment: "")) {
                        SettingsActivationHandler.openSettings(appState: appState)
                    }
                    .keyboardShortcut(",", modifiers: .command)
                    Divider()
                    Button(String(localized: "Quit Equinox", bundle: .equinox, comment: "")) {
                        NSApp.terminate(nil)
                    }
                    .keyboardShortcut("q", modifiers: .command)
                }
            }

            HStack(spacing: EquinoxDesign.spacingSM) {
                monthNavigation
                Spacer(minLength: 0)
                newEventButton
            }
        }
        .frame(height: metrics.commandBarHeight)
    }

    private var dragHandle: some View {
        // The entire gap remains draggable. Keep its grip anchored beside the pin as the month changes.
        PanelDragHandle()
            .frame(minWidth: metrics.toolbarButtonSize, maxWidth: .infinity, minHeight: metrics.toolbarButtonSize)
            .overlay(alignment: .trailing) {
                VStack(spacing: EquinoxDesign.spacingMicro) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: EquinoxDesign.spacingMicro) {
                            ForEach(0..<5, id: \.self) { _ in
                                Circle().frame(width: EquinoxDesign.spacingMicro, height: EquinoxDesign.spacingMicro)
                            }
                        }
                    }
                }
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .padding(.trailing, EquinoxDesign.spacingSM)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .help(String(localized: "Drag to move the pinned panel", bundle: .equinox, comment: "Pinned calendar drag handle"))
    }

    private var monthNavigation: some View {
        HStack(spacing: 0) {
            PanelIconButton(
                symbol: "chevron.left",
                help: String(localized: "Previous month", bundle: .equinox, comment: ""),
                buttonSize: metrics.toolbarButtonSize
            ) {
                appState.goToPreviousMonth()
            }
            .disabled(!appState.events.canGoToPreviousMonth)

            Button {
                appState.goToToday()
            } label: {
                Text(String(localized: "Today", bundle: .equinox, comment: "Return to today's date"))
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, EquinoxDesign.spacingXS)
                    .frame(minHeight: metrics.toolbarButtonSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PanelButtonStyle())
            .keyboardShortcut("t", modifiers: [])
            .help(String(localized: "Go to Today   T", bundle: .equinox, comment: ""))

            PanelIconButton(
                symbol: "chevron.right",
                help: String(localized: "Next month", bundle: .equinox, comment: ""),
                buttonSize: metrics.toolbarButtonSize
            ) {
                appState.goToNextMonth()
            }
            .disabled(!appState.events.canGoToNextMonth)
        }
        .fixedSize()
        .background(EquinoxDesign.ColorToken.interactionRest, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
    }

    private var newEventButton: some View {
        Button {
            appState.presentNewEvent(on: appState.events.selectedDate)
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(appState.panel.newEventAction.title, systemImage: appState.panel.newEventAction.symbol)
                Text(appState.panel.newEventAction.title)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(EquinoxDesign.ColorToken.actionText)
            .lineLimit(1)
            .padding(.horizontal, EquinoxDesign.spacingMD)
            .frame(minHeight: metrics.toolbarButtonSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelButtonStyle())
        .background(EquinoxDesign.ColorToken.actionTint, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
        .keyboardShortcut("n", modifiers: .command)
        .help(appState.panel.newEventAction == .create
            ? String(localized: "New Event   ⌘N", bundle: .equinox, comment: "")
            : String(localized: "Resume draft   ⌘N", bundle: .equinox, comment: "Resume the collapsed event form"))
    }

    private var monthMenu: some View {
        let calendar = appState.displayCalendar
        let names = calendar.standaloneMonthSymbols.map { $0.capitalized(with: calendar.locale) }
        let month = appState.events.monthDate.monthIndex
        return dateMenu(
            String(localized: "Choose month", bundle: .equinox, comment: "Month navigator help"),
            selection: Binding(get: { appState.events.monthDate.monthIndex }, set: { month in
                navigateByMonths(month - appState.events.selectedDate.monthIndex)
            }),
            choices: names.indices, title: { names[$0] }
        ) {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: names[month])
                Text(verbatim: calendar.shortStandaloneMonthSymbols[month].capitalized(with: calendar.locale))
            }
            .font(EquinoxDesign.calendarTitleFont(size: metrics.calendarTitleFontSize))
        }
    }

    private var yearMenu: some View {
        let year = appState.events.monthDate.year
        let count = 9
        let first = min(max(year - count / 2, CalendarDate.minYear), CalendarDate.maxYear - count + 1)
        let format = IntegerFormatStyle<Int>.number.grouping(.never).locale(appState.displayCalendar.locale ?? EquinoxFormatters.appLocale)
        return dateMenu(
            String(localized: "Choose year", bundle: .equinox, comment: "Calendar year navigator help"),
            selection: Binding(get: { appState.events.monthDate.year }, set: { year in
                navigateByMonths((year - appState.events.selectedDate.year) * 12)
            }),
            choices: first..<(first + count), title: { $0.formatted(format) }
        ) {
            Text(year, format: format)
                .font(EquinoxDesign.calendarYearFont(size: metrics.calendarTitleFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        }
    }

    private func dateMenu(_ help: String, selection: Binding<Int>, choices: Range<Int>, title: @escaping (Int) -> String,
                          @ViewBuilder label: () -> some View) -> some View {
        let selectedTitle = title(selection.wrappedValue)
        return Menu {
            Picker(help, selection: selection) {
                ForEach(choices, id: \.self) { value in
                    Text(verbatim: title(value)).tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: EquinoxDesign.spacingXS) {
                label()
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .lineLimit(1)
            .padding(.horizontal, EquinoxDesign.spacingXS)
            .frame(minHeight: metrics.toolbarButtonSize)
            .contentShape(Rectangle())
            .accessibilityRepresentation { Text(verbatim: selectedTitle) }
        }
        .menuIndicator(.hidden)
        .buttonStyle(PanelButtonStyle())
        .help(help)
        .accessibilityLabel(Text(verbatim: selectedTitle))
        .accessibilityHint(Text(verbatim: help))
    }

    private func navigateByMonths(_ delta: Int) {
        let target = appState.events.selectedDate.addingMonthsPreservingDay(delta)
        appState.selectDate(target)
    }

    private var showsAgendaBinding: Binding<Bool> {
        Binding(
            get: { appState.preferences.showsAgenda },
            set: { appState.preferences.showsAgenda = $0 }
        )
    }
}

struct PanelDragHandle: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}
