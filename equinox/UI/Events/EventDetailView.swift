import SwiftUI

struct EventDetailView: View {
    @Bindable var appState: AppState
    let event: DayEvent
    let metrics: SizeMetrics
    @State private var isDeleting = false
    @State private var pendingDeletion: DayEvent?
    @State private var actionError: String?

    var body: some View {
        let sourceJoinURL = event.sourceJoinURL ?? event.joinURL
        let eventLinkURL = JoinURLPresentation.supplementalEventURL(eventURL: event.url, sourceJoinURL: sourceJoinURL)
        let rows = metadataRows
        EventDrawerScaffold(
            title: String(localized: "Event Details", bundle: .equinox, comment: "Event detail sheet title"),
            metrics: metrics,
            destructiveTitle: event.allowsDeletion
                ? String(localized: "Delete", bundle: .equinox, comment: "")
                : nil,
            isDestructiveInProgress: isDeleting,
            onCancel: { appState.dismissEventDrawer() },
            onDestructive: event.allowsDeletion ? { pendingDeletion = event } : nil
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingLG) {
                    if let actionError {
                        ModalErrorBanner(message: actionError)
                    }

                    EventDetailHeroHeader(event: event)

                    Divider()
                    EventDetailMetadataCard(rows: Array(rows.prefix(1)))

                    if event.joinURL != nil || eventLinkURL != nil {
                        VStack(spacing: EquinoxDesign.spacingSM) {
                            if let url = event.joinURL {
                                EquinoxJoinButton(url: url, variant: .full, action: { openURL(url, fallback: sourceJoinURL) })
                            }
                            if let url = eventLinkURL {
                                EventDetailLinkButton(url: url, action: { openURL(url) })
                            }
                        }
                    }

                    if rows.count > 1 {
                        EventDetailMetadataCard(rows: Array(rows.dropFirst()))
                    }
                    if let displayNotes = JoinURLDetection.notesForDisplay(notes: event.notes, excludingJoinURL: sourceJoinURL) {
                        EventDetailNotesCard(notes: displayNotes)
                    }
                }
                .padding(ModalDesign.contentPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(item: $pendingDeletion) { occurrence in
            ModalConfirmDialog(
                title: EventDeletionConfirmation.title(isRecurring: occurrence.isRecurring),
                message: EventDeletionConfirmation.message(for: occurrence, calendar: appState.calendar),
                confirmTitle: String(localized: "Delete", bundle: .equinox, comment: ""),
                onConfirm: {
                    pendingDeletion = nil
                    deleteEvent(occurrence)
                },
                onCancel: { pendingDeletion = nil }
            )
            .equinoxSheetPresentation(style: BackgroundStyle(rawValue: appState.preferences.backgroundStyle) ?? .glass)
        }
    }

    private func openURL(_ url: URL, fallback: URL? = nil) {
        actionError = URLOpener.open(url, fallback: fallback)
            ? nil : String(localized: "Could not open the link.", bundle: .equinox, comment: "URL open error")
    }

    private var metadataRows: [EventDetailMetadataRowModel] {
        var rows: [EventDetailMetadataRowModel] = [
            EventDetailMetadataRowModel(
                symbol: "clock",
                title: String(localized: "When", bundle: .equinox, comment: "Event detail metadata label"),
                value: EquinoxFormatters.eventInterval(for: event, calendar: appState.calendar),
                tint: .secondary
            )
        ]

        if let location = event.location, !location.isEmpty {
            rows.append(
                EventDetailMetadataRowModel(
                    symbol: "mappin.and.ellipse",
                    title: String(localized: "Location", bundle: .equinox, comment: "Event detail metadata label"),
                    value: location,
                    tint: .secondary
                )
            )
        }

        return rows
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

private struct EventDetailLinkButton: View {
    let url: URL
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: EquinoxDesign.spacingMD) {
                Image(systemName: "link")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(EquinoxDesign.ColorToken.actionText)
                    .frame(
                        width: EquinoxDesign.ControlWidth.metadataIcon,
                        height: EquinoxDesign.ControlWidth.metadataIcon
                    )

                VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                    Text(String(localized: "Open Link", bundle: .equinox, comment: "Event URL action"))
                        .font(.headline)
                    Text(url.host() ?? url.absoluteString)
                        .font(.subheadline)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, EquinoxDesign.spacingSM)
            .padding(.vertical, EquinoxDesign.spacingSM)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .equinoxCard(style: .row, isHovered: isHovered)
        .onHover { isHovered = $0 }
        .animation(
            EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion),
            value: isHovered
        )
        .accessibilityLabel(String(localized: "Open Link", bundle: .equinox, comment: "Event URL action"))
        .accessibilityHint(url.absoluteString)
    }
}
