import SwiftUI

struct EventDetailHeroHeader: View {
    let event: DayEvent

    private var isDeclined: Bool {
        event.participationStatus == .declined
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
            Text(event.title)
                .font(.title.weight(.semibold))
                .foregroundStyle(isDeclined ? EquinoxDesign.ColorToken.textSecondary : .primary)
                .strikethrough(isDeclined)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: EquinoxDesign.spacingMD) { eventLabels }
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) { eventLabels }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var eventLabels: some View {
        EventDetailCalendarLabel(title: event.calendarTitle, color: event.swiftUIColor)
        if let status = event.participationStatus {
            EventDetailStatusLabel(status: status)
        }
    }
}

struct EventDetailCalendarLabel: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: EquinoxDesign.spacingXS) {
            Circle()
                .fill(color)
                .frame(width: EquinoxDesign.ChipMetrics.detailDotSize, height: EquinoxDesign.ChipMetrics.detailDotSize)
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
    }
}

struct EventDetailStatusLabel: View {
    let status: EventParticipationStatus

    var body: some View {
        Label(status.detailStatusLabel, systemImage: status.detailSymbolName)
            .font(.subheadline)
            .foregroundStyle(status.chipForeground)
            .fixedSize()
    }
}

struct EventDetailMetadataCard: View {
    let rows: [EventDetailMetadataRowModel]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                EventDetailMetadataRow(model: row)
                if index < rows.count - 1 {
                    SettingsDivider()
                }
            }
        }
        .padding(.horizontal, EquinoxDesign.spacingSM)
    }
}

struct EventDetailMetadataRowModel {
    let symbol: String
    let title: String?
    let value: String
}

struct EventDetailMetadataRow: View {
    let model: EventDetailMetadataRowModel

    var body: some View {
        HStack(alignment: .top, spacing: EquinoxDesign.spacingMD) {
            Image(systemName: model.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .frame(width: EquinoxDesign.ControlWidth.metadataIcon, height: EquinoxDesign.ControlWidth.metadataIcon)

            VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                if let title = model.title {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                }
                Text(model.value)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, EquinoxDesign.spacingXS)
    }
}

struct EventDetailNotesCard: View {
    let notes: String

    var body: some View {
        EventDetailMetadataRow(model: EventDetailMetadataRowModel(
            symbol: "note.text",
            title: String(localized: "Notes", bundle: .equinox, comment: "Event detail notes section"),
            value: notes
        ))
        .textSelection(.enabled)
        .padding(.horizontal, EquinoxDesign.spacingSM)
    }
}

private extension EventParticipationStatus {
    var detailSymbolName: String {
        switch self {
        case .unknown, .pending: "clock.badge.questionmark"
        case .accepted: "checkmark.circle.fill"
        case .tentative: "questionmark.circle.fill"
        case .declined: "xmark.circle.fill"
        case .delegated: "person.2.fill"
        case .completed: "checkmark.circle.fill"
        case .inProcess: "clock.arrow.circlepath"
        }
    }
}
