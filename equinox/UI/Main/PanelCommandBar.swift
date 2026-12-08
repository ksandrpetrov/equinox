import SwiftUI

struct PanelCommandBar: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics

    private var displayedMonthDate: Date {
        appState.events.monthDate.date(in: appState.calendar)
    }

    private var monthTitle: String {
        EquinoxFormatters.formatter(key: "month.standalone") { $0.dateFormat = "LLLL" }
            .string(from: displayedMonthDate)
            .capitalized(with: EquinoxFormatters.appLocale)
    }

    private var yearTitle: String {
        EquinoxFormatters.formatter(key: "year.numeric") { $0.dateFormat = "yyyy" }
            .string(from: displayedMonthDate)
    }

    private var shortMonthTitle: String {
        EquinoxFormatters.formatter(key: "month.standalone.short") { $0.dateFormat = "LLL" }
            .string(from: displayedMonthDate)
            .capitalized(with: EquinoxFormatters.appLocale)
    }

    private var monthSymbols: [String] {
        let symbols = EquinoxFormatters.formatter(key: "month.standalone.symbols") { _ in }
            .standaloneMonthSymbols ?? []
        return Array(symbols.prefix(12))
    }

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingXS) {
            HStack(spacing: EquinoxDesign.spacingSM) {
                monthMenu
                    .frame(maxWidth: .infinity, alignment: .leading)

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

            HStack(spacing: EquinoxDesign.spacingXS) {
                Button {
                    appState.presentNewEvent(on: appState.events.selectedDate)
                } label: {
                    Label(appState.panel.newEventActionTitle,
                          systemImage: appState.panel.collapsedNewEvent == nil ? "plus" : "square.and.pencil")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(EquinoxDesign.ColorToken.actionText)
                        .lineLimit(1)
                        .padding(.horizontal, EquinoxDesign.spacingSM)
                        .frame(minHeight: metrics.toolbarButtonSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PanelButtonStyle())
                .keyboardShortcut("n", modifiers: .command)
                .help(appState.panel.collapsedNewEvent == nil
                    ? String(localized: "New Event   ⌘N", bundle: .equinox, comment: "")
                    : String(localized: "Resume draft   ⌘N", bundle: .equinox, comment: "Resume the collapsed event form"))

                if appState.isPinned {
                    ZStack {
                        Image(systemName: "line.3.horizontal")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        PanelDragHandle()
                    }
                    .frame(minWidth: metrics.toolbarButtonSize, maxWidth: .infinity, minHeight: metrics.toolbarButtonSize)
                    .help(String(localized: "Drag to move the pinned panel", bundle: .equinox, comment: "Pinned calendar drag handle"))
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
        }
        .frame(height: metrics.commandBarHeight)
        .overlay(alignment: .bottom) {
            if appState.events.shouldShowLoadingIndicator {
                ProgressView()
                    .progressViewStyle(.linear)
                    .controlSize(.mini)
                    .tint(EquinoxDesign.ColorToken.action)
                    .padding(.horizontal, EquinoxDesign.spacingSM)
                    .accessibilityLabel(String(localized: "Loading events", bundle: .equinox, comment: ""))
            }
        }
    }

    private var monthMenu: some View {
        Menu {
            Button {
                navigateByMonths(-12)
            } label: {
                Label(String(localized: "Previous year", bundle: .equinox, comment: "Month navigator action"), systemImage: "chevron.backward.2")
            }
            .disabled(appState.events.selectedDate.year <= CalendarDate.minYear)

            Button {
                appState.goToToday()
            } label: {
                Label(String(localized: "Go to Today", bundle: .equinox, comment: ""), systemImage: "calendar")
            }

            Button {
                navigateByMonths(12)
            } label: {
                Label(String(localized: "Next year", bundle: .equinox, comment: "Month navigator action"), systemImage: "chevron.forward.2")
            }
            .disabled(appState.events.selectedDate.year >= CalendarDate.maxYear)

            Divider()

            ForEach(Array(monthSymbols.enumerated()), id: \.offset) { index, name in
                Button {
                    navigateToMonth(index)
                } label: {
                    if index == appState.events.monthDate.monthIndex {
                        Label(name.capitalized(with: EquinoxFormatters.appLocale), systemImage: "checkmark")
                    } else {
                        Text(name.capitalized(with: EquinoxFormatters.appLocale))
                    }
                }
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                monthLabel(monthTitle)
                monthLabel(shortMonthTitle)
            }
            .lineLimit(1)
            .padding(.horizontal, EquinoxDesign.spacingSM)
            .frame(maxWidth: .infinity, minHeight: metrics.toolbarButtonSize, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityRepresentation { Text(verbatim: "\(monthTitle) \(yearTitle)") }
        }
        .menuIndicator(.hidden)
        .buttonStyle(PanelButtonStyle())
        .help(String(localized: "Choose month", bundle: .equinox, comment: "Month navigator help"))
        .accessibilityLabel("\(monthTitle) \(yearTitle)")
        .accessibilityHint(String(localized: "Choose month", bundle: .equinox, comment: "Month navigator help"))
        .accessibilityAddTraits(.isHeader)
    }

    private func monthLabel(_ title: String) -> some View {
        HStack(spacing: EquinoxDesign.spacingXS) {
            Text(title)
                .font(EquinoxDesign.calendarTitleFont(size: metrics.calendarTitleFontSize))
            Text(yearTitle)
                .font(EquinoxDesign.calendarYearFont(size: metrics.calendarTitleFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        }
    }

    private func navigateToMonth(_ monthIndex: Int) {
        let delta = monthIndex - appState.events.selectedDate.monthIndex
        navigateByMonths(delta)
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
