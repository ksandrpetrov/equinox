import SwiftUI

struct MenuBarIconView: View {
    let text: String
    let iconStyle: MenuBarIconStyle
    let showMeetingIndicator: Bool
    let shouldShowMeetingIndicator: Bool
    var forPreview = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var ink: Color {
        if forPreview {
            return colorScheme == .dark ? MenuBarDesign.previewInkDark : MenuBarDesign.previewInkLight
        }
        return MenuBarDesign.templateInk
    }

    private var outline: Bool { iconStyle == .classic }
    private var meeting: Bool { showMeetingIndicator && shouldShowMeetingIndicator }

    var body: some View {
        HStack(spacing: MenuBarDesign.meetingSpacing) {
            if meeting {
                MenuBarMeetingGlyph()
            }
            dateBadge
        }
        .frame(height: MenuBarDesign.barHeight + (outline ? MenuBarDesign.classicBadgeVerticalPadding * 2 : 0))
        .foregroundStyle(ink)
    }

    @ViewBuilder
    private var dateBadge: some View {
        // Reserve two digits even on the first of the month, without constraining a localized date.
        let textView = ZStack {
            Text(verbatim: "00").hidden().accessibilityHidden(true)
            Text(verbatim: text)
        }
        .font(MenuBarDesign.dateFont(style: iconStyle))
        .fixedSize()

        switch iconStyle {
        case .compact:
            textView
        case .classic:
            textView
                .padding(.horizontal, MenuBarDesign.classicBadgeHorizontalPadding)
                .padding(.vertical, MenuBarDesign.classicBadgeVerticalPadding)
                .background {
                    RoundedRectangle(cornerRadius: MenuBarDesign.badgeRadius, style: .continuous)
                        .strokeBorder(ink, lineWidth: max(EquinoxDesign.hairlineWidth, 1 / displayScale))
                }
        case .minimal:
            ZStack {
                RoundedRectangle(cornerRadius: MenuBarDesign.badgeRadius, style: .continuous)
                    .fill(ink)
                textView
                    .padding(.horizontal, MenuBarDesign.badgeHorizontalPadding)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
        }
    }
}

/// Shared meeting indicator glyph so the menu bar icon and hidden-icon fallback
/// stay visually identical. Rendered as a template so the system tints it.
struct MenuBarMeetingGlyph: View {
    var body: some View {
        Image(systemName: "video.fill")
            .font(MenuBarDesign.meetingIconFont())
            .symbolRenderingMode(.monochrome)
            .fixedSize()
    }
}

struct MenuBarIconRenderer {
    private enum Content: Equatable {
        case date(String, style: Int, meeting: Bool)
        case meeting
        case fallback
    }

    private var lastRender: (content: Content, scale: CGFloat, image: NSImage)?

    @MainActor
    mutating func statusImage(prefs: PreferencesStore, calendar: Calendar, today: CalendarDate,
                              meetingIsDue: Bool, clockIsVisible: Bool, scale: CGFloat) -> NSImage? {
        let meeting = prefs.showMeetingIndicator && meetingIsDue
        let content: Content
        if !prefs.isIconHidden {
            content = .date(Self.iconText(prefs: prefs, calendar: calendar, today: today),
                            style: prefs.menuBarIconType, meeting: meeting)
        } else if meeting {
            content = .meeting
        } else if !clockIsVisible {
            content = .fallback
        } else {
            return nil
        }
        if let lastRender, lastRender.content == content, lastRender.scale == scale { return lastRender.image }
        let image: NSImage?
        switch content {
        case .date(let text, _, _):
            image = Self.iconImage(text: text, prefs: prefs, shouldShowMeetingIndicator: meeting, scale: scale)
        case .meeting: image = Self.meetingIndicatorImage(scale: scale)
        case .fallback: image = Self.hiddenDateFallbackImage(scale: scale)
        }
        if let image { lastRender = (content, scale, image) }
        return image
    }

    @MainActor
    static func iconImage(text: String, prefs: PreferencesStore, shouldShowMeetingIndicator: Bool, scale: CGFloat) -> NSImage? {
        let view = MenuBarIconView(
            text: text,
            iconStyle: MenuBarIconStyle(rawValue: prefs.menuBarIconType) ?? .minimal,
            showMeetingIndicator: prefs.showMeetingIndicator,
            shouldShowMeetingIndicator: shouldShowMeetingIndicator
        )
        guard let image = rasterize(view, colorScheme: .light, scale: scale) else { return nil }
        image.isTemplate = true
        return image
    }

    /// Standalone meeting indicator for the hidden-icon menu bar fallback.
    @MainActor
    static func meetingIndicatorImage(scale: CGFloat) -> NSImage? {
        let view = MenuBarMeetingGlyph()
            .foregroundStyle(MenuBarDesign.templateInk)
            .frame(height: MenuBarDesign.barHeight)
        guard let image = rasterize(view, colorScheme: .light, scale: scale) else { return nil }
        image.isTemplate = true
        return image
    }

    /// Keeps the status item reachable when both the date badge and clock are disabled.
    @MainActor
    static func hiddenDateFallbackImage(scale: CGFloat) -> NSImage? {
        let view = Image(systemName: "calendar")
            .font(.body.weight(.medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(MenuBarDesign.templateInk)
            .frame(height: MenuBarDesign.barHeight)
        guard let image = rasterize(view, colorScheme: .light, scale: scale) else { return nil }
        image.isTemplate = true
        return image
    }

    @MainActor
    static func iconText(prefs: PreferencesStore, calendar: Calendar, today: CalendarDate) -> String {
        if prefs.showMonthInIcon || prefs.showDayOfWeekInIcon {
            let locale = EquinoxFormatters.appLocale
            var template = "d"
            if prefs.showMonthInIcon { template += "MMM" }
            if prefs.showDayOfWeekInIcon { template += "EEE" }
            let formatter = EquinoxFormatters.formatter(
                key: "menuBar.icon.\(template)",
                locale: locale,
                timeZone: calendar.timeZone
            ) {
                $0.dateFormat = DateFormatter.dateFormat(
                    fromTemplate: template,
                    options: 0,
                    locale: locale
                )
            }
            return formatter.string(from: today.date(in: calendar))
        }
        return "\(today.day)"
    }

    @MainActor
    static func previewImage(text: String, iconStyle: MenuBarIconStyle, colorScheme: ColorScheme, scale: CGFloat) -> NSImage? {
        let view = MenuBarIconView(
            text: text,
            iconStyle: iconStyle,
            showMeetingIndicator: false,
            shouldShowMeetingIndicator: false,
            forPreview: true
        )
        .padding(.horizontal, MenuBarDesign.previewHorizontalPadding)
        .padding(.vertical, MenuBarDesign.previewVerticalPadding)
        return rasterize(view, colorScheme: colorScheme, scale: scale)
    }

    /// Rasterizes a view at the display's pixel scale so text stays crisp in the
    /// menu bar instead of being rendered at 1x and upscaled by the system.
    @MainActor
    private static func rasterize(_ view: some View, colorScheme: ColorScheme, scale: CGFloat) -> NSImage? {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, colorScheme).environment(\.displayScale, scale))
        renderer.isOpaque = false
        renderer.scale = scale
        guard let cgImage = renderer.cgImage else { return nil }
        let size = NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
        return NSImage(cgImage: cgImage, size: size)
    }
}
