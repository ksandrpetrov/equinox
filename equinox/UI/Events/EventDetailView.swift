import SwiftUI

struct EventDetailView: View {
    @Bindable var appState: AppState
    let event: DayEvent
    let metrics: SizeMetrics
    var pasteboard: NSPasteboard = .general
    @State private var showsDeletionConfirmation = false
    @State private var actionError: ActionError?
    @State private var copiedChange: Int?

    private enum ActionError {
        case copyMeetingLink, openMeeting, openEventLink, openLocation, openNoteLink, deleteEvent

        var message: String {
            switch self {
            case .copyMeetingLink:
                String(localized: "Could not copy the meeting link.", bundle: .equinox, comment: "Clipboard write failed")
            case .openMeeting, .openEventLink, .openLocation, .openNoteLink:
                String(localized: "Could not open the link.", bundle: .equinox, comment: "URL open error")
            case .deleteEvent:
                String(localized: "Could not delete event", bundle: .equinox, comment: "Delete event failure")
            }
        }
    }

    private var isDeleting: Bool { appState.events.isDeleting(event) }

    var body: some View {
        let calendarTitles = EquinoxFormatters.calendarTitlesWithSource(in: appState.events.calendarEntries)
        let calendarTitle = calendarTitles[event.calendarIdentifier] ?? event.calendarTitle
        EventDrawerScaffold(
            metrics: metrics,
            isDestructiveInProgress: isDeleting,
            onCancel: { appState.dismissEventDrawer() },
            header: { inspectorHeader(calendarTitle: calendarTitle) }
        ) {
            VStack(spacing: 0) {
                if let message = appState.panel.detailDeletionError ?? actionError?.message {
                    ModalErrorBanner(message: message)
                        .padding(.horizontal, ModalDesign.contentPadding)
                        .padding(.vertical, EquinoxDesign.spacingSM)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: EquinoxDesign.spacingLG) {
                        EventDetailHeroHeader(event: event, calendar: appState.calendar,
                                              now: appState.events.currentTime, metrics: metrics)

                        if let url = event.joinURL { meetingActions(for: url, calendarTitle: calendarTitle) }
                        EventDetailMetadataCard(event: event, pasteboard: pasteboard, resolveEvent: appState.eventInDetailDrawer(matching:))
                            .environment(\.openURL, OpenURLAction { url in
                                openURL(url, onFailure: url == event.url ? .openEventLink : .openLocation) ? .handled : .discarded
                            })

                        if let displayNotes = JoinURLDetection.notesForDisplay(
                            notes: event.notes, excludingJoinURL: event.sourceJoinURL ?? event.joinURL
                        ) {
                            EventDetailNotesCard(notes: displayNotes)
                                .environment(\.openURL, OpenURLAction { openURL($0, onFailure: .openNoteLink) ? .handled : .discarded })
                        }
                    }
                    .padding(ModalDesign.contentPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onChange(of: event) { previous, current in
            let invitationChanged = (previous.sourceJoinURL ?? previous.joinURL) != (current.sourceJoinURL ?? current.joinURL)
            if invitationChanged { copiedChange = nil }
            switch actionError {
            case .copyMeetingLink where invitationChanged,
                 .openMeeting where invitationChanged || previous.joinURL != current.joinURL,
                 .openEventLink where previous.url != current.url,
                 .openLocation where previous.location != current.location,
                 .openNoteLink where previous.notes != current.notes:
                actionError = nil
            default: break
            }
        }
        .task(id: copiedChange) {
            guard copiedChange != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copiedChange = nil }
        }
        .sheet(isPresented: $showsDeletionConfirmation) {
            EventDeletionConfirmation(
                event: event, calendar: appState.calendar, calendarTitleWithSource: calendarTitle,
                onConfirm: {
                    showsDeletionConfirmation = false
                    deleteEvent(event)
                },
                onCancel: { showsDeletionConfirmation = false }
            )
            .equinoxSheetPresentation(style: BackgroundStyle(rawValue: appState.preferences.backgroundStyle) ?? .glass)
        }
    }

    private func inspectorHeader(calendarTitle: String) -> some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            if calendarTitle.isEmpty {
                Text(String(localized: "Event Details", bundle: .equinox, comment: "Inspector title when the event has no calendar name"))
            } else {
                EventDetailCalendarLabel(title: calendarTitle, color: event.swiftUIColor)
                    .truncationMode(.middle)
                    .help(calendarTitle)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel(String(localized: "Calendar", bundle: .equinox, comment: "Calendar containing this event"))
                    .accessibilityValue(calendarTitle)
            }
            Spacer(minLength: 0)
            if isDeleting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: metrics.toolbarButtonSize, height: metrics.toolbarButtonSize)
                    .accessibilityLabel(String(localized: "Deleting event", bundle: .equinox, comment: "Deletion progress in the inspector"))
            } else if event.allowsDeletion {
                PanelIconMenuButton(
                    symbol: "ellipsis",
                    help: String(localized: "Event actions", bundle: .equinox, comment: "Menu for the selected event"),
                    buttonSize: metrics.toolbarButtonSize
                ) {
                    if event.joinURL != nil {
                        copyMeetingLinkButton()
                        Divider()
                    }
                    Button(role: .destructive) { showsDeletionConfirmation = true } label: {
                        Label(String(localized: "Delete event…", bundle: .equinox, comment: "Open the event deletion confirmation"),
                              systemImage: "trash")
                    }
                }
            }
        }
    }

    private func meetingActions(for url: URL, calendarTitle: String) -> some View {
        let source = event.sourceJoinURL ?? url
        let isUrgent = MeetingIndicator.isJoinActionUrgent(event, now: appState.events.currentTime, calendar: appState.calendar)
        let title = EquinoxFormatters.joinMeetingLabel(for: event, calendar: appState.calendar, calendarTitle: calendarTitle)
        return HStack(spacing: EquinoxDesign.spacingSM) {
            EquinoxJoinButton(url: url, accessibilityTitle: title, metrics: metrics, isUrgent: isUrgent) {
                openURL(url, fallback: source, onFailure: .openMeeting)
            }
            .contextMenu { copyMeetingLinkButton() }
            copyMeetingLinkButton(presentation: .icon(size: metrics.meetingActionHeight,
                                                      confirmation: copiedChange == nil ? nil : copiedMessage))
        }
    }

    private var copiedMessage: String {
        String(localized: "Meeting link copied", bundle: .equinox, comment: "Confirmation after copying the invitation URL")
    }

    private func copyMeetingLinkButton(presentation: EventCopyButton.Presentation = .menu) -> some View {
        EventCopyButton(text: {
            guard let current = appState.eventInDetailDrawer(matching: event), let link = current.joinURL else { return nil }
            return (current.sourceJoinURL ?? link).absoluteString
        },
                        title: String(localized: "Copy Meeting Link", bundle: .equinox, comment: "Copy the original meeting URL"),
                        pasteboard: pasteboard, presentation: presentation) { success in
            copiedChange = success ? pasteboard.changeCount : nil
            actionError = success ? nil : .copyMeetingLink
            AccessibilityNotification.Announcement(success ? copiedMessage : ActionError.copyMeetingLink.message).post()
        }
    }

    @discardableResult
    private func openURL(_ url: URL, fallback: URL? = nil, onFailure: ActionError) -> Bool {
        let opened = URLOpener.open(url, fallback: fallback)
        actionError = opened ? nil : onFailure
        return opened
    }

    private func deleteEvent(_ occurrence: DayEvent) {
        guard !isDeleting else { return }
        actionError = nil
        guard let target = occurrence.deletionTarget else {
            actionError = .deleteEvent
            return
        }
        Task {
            guard appState.panel.eventInDetailDrawer?.deletionTarget == target else { return }
            await appState.deleteEvent(target)
        }
    }
}
