import SwiftUI

struct EventDetailView: View {
    @Bindable var appState: AppState
    let event: DayEvent
    let metrics: SizeMetrics
    @State private var isDeleting = false
    @State private var pendingDeletion: DayEvent?
    @State private var actionError: String?

    var body: some View {
        let calendarTitles = EquinoxFormatters.calendarTitlesWithSource(in: appState.events.calendarEntries)
        EventDrawerScaffold(
            title: String(localized: "Event Details", bundle: .equinox, comment: "Event detail sheet title"),
            metrics: metrics,
            isDestructiveInProgress: isDeleting,
            onCancel: { appState.dismissEventDrawer() },
            onDestructive: event.allowsDeletion ? { pendingDeletion = event } : nil
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingLG) {
                    if let actionError {
                        ModalErrorBanner(message: actionError)
                    }

                    EventDetailHeroHeader(event: event, metrics: metrics, calendarTitleWithSource: calendarTitles[event.calendarIdentifier])
                        .id(event.id)

                    VStack(spacing: EquinoxDesign.spacingSM) {
                        EventDetailMetadataCard(event: event, calendar: appState.calendar) { openURL($0) }
                        if let url = event.joinURL { meetingButton(for: url) }
                    }

                    if let displayNotes = JoinURLDetection.notesForDisplay(
                        notes: event.notes, excludingJoinURL: event.sourceJoinURL ?? event.joinURL
                    ) {
                        EventDetailNotesCard(notes: displayNotes)
                    }
                }
                .padding(ModalDesign.contentPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(item: $pendingDeletion) { occurrence in
            EventDeletionConfirmation(
                event: occurrence, calendar: appState.calendar,
                calendarTitleWithSource: calendarTitles[occurrence.calendarIdentifier],
                onConfirm: {
                    pendingDeletion = nil
                    deleteEvent(occurrence)
                },
                onCancel: { pendingDeletion = nil }
            )
            .equinoxSheetPresentation(style: BackgroundStyle(rawValue: appState.preferences.backgroundStyle) ?? .glass)
        }
    }

    private func meetingButton(for url: URL) -> some View {
        let source = event.sourceJoinURL ?? url
        let isUrgent = MeetingIndicator.isJoinActionUrgent(event, now: appState.events.currentTime, calendar: appState.calendar)
        return EquinoxJoinButton(url: url, eventTitle: event.title, metrics: metrics, isUrgent: isUrgent) {
            openURL(url, fallback: source)
        }
            .contextMenu {
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(source.absoluteString, forType: .string)
                } label: {
                    Label(String(localized: "Copy Meeting Link", bundle: .equinox, comment: "Copy the original meeting URL"),
                          systemImage: "doc.on.doc")
                }
            }
    }

    private func openURL(_ url: URL, fallback: URL? = nil) {
        actionError = URLOpener.open(url, fallback: fallback)
            ? nil : String(localized: "Could not open the link.", bundle: .equinox, comment: "URL open error")
    }

    private func deleteEvent(_ occurrence: DayEvent) {
        guard !isDeleting else { return }
        actionError = nil
        guard let target = occurrence.deletionTarget else {
            actionError = String(localized: "Could not delete event", bundle: .equinox, comment: "Delete event failure")
            return
        }
        isDeleting = true
        Task {
            actionError = await appState.deleteEvent(target)
            // The facade closes only this occurrence. A store update may already
            // have replaced its drawer while the deletion or reload was pending.
            isDeleting = false
        }
    }
}
