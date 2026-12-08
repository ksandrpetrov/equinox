import AppKit

@Observable @MainActor
final class PreferencesStore {
    static let shared = PreferencesStore(localization: .shared)

    private let defaults: UserDefaults
    private let notificationCenter: NotificationCenter
    private let localization: EquinoxLocalization
    private var isLoading = true

    var isPinnedPanelVisible = false { didSet { persist(isPinnedPanelVisible, forKey: kPinnedPanelVisible) } }
    var isPanelPinned = false { didSet { persist(isPanelPinned, forKey: kPanelPinned) } }
    var showsAgenda = true {
        didSet {
            persist(showsAgenda, forKey: kShowAgenda)
            if !isLoading { notifyVisibleGridPreferencesChanged() }
        }
    }
    var weekStartWeekday: Int = 0 {
        didSet {
            persist(weekStartWeekday, forKey: kWeekStartDOW)
            if !isLoading { notifyVisibleGridPreferencesChanged() }
        }
    }
    var highlightedWeekdays = 0 { didSet { persist(highlightedWeekdays, forKey: kHighlightedDOWs) } }
    var showWeeks = false { didSet { persist(showWeeks, forKey: kShowWeeks) } }
    var showEventDots = true { didSet { persist(showEventDots, forKey: kShowEventDots) } }
    var showLocation = false { didSet { persist(showLocation, forKey: kShowLocation) } }
    var showDaysWithNoEvents = false { didSet { persist(showDaysWithNoEvents, forKey: kShowDaysWithNoEventsInAgenda) } }
    var menuBarIconType = MenuBarIconStyle.minimal.rawValue {
        didSet {
            persist(menuBarIconType, forKey: kMenuBarIconType)
            notifyMenuBarAppearanceChanged()
        }
    }
    var showMonthInIcon = false {
        didSet {
            persist(showMonthInIcon, forKey: kShowMonthInIcon)
            notifyMenuBarAppearanceChanged()
        }
    }
    var showDayOfWeekInIcon = false {
        didSet {
            persist(showDayOfWeekInIcon, forKey: kShowDayOfWeekInIcon)
            notifyMenuBarAppearanceChanged()
        }
    }
    var isIconHidden = false {
        didSet {
            persist(isIconHidden, forKey: kHideIcon)
            notifyMenuBarAppearanceChanged()
        }
    }
    var clockFormat: String? = nil {
        didSet {
            guard !isLoading else { return }
            if let clockFormat { defaults.set(clockFormat, forKey: kClockFormat) }
            else { defaults.removeObject(forKey: kClockFormat) }
            notifyMenuBarAppearanceChanged()
        }
    }
    var showMeetingIndicator = false {
        didSet {
            persist(showMeetingIndicator, forKey: kShowMeetingIndicator)
            notifyMenuBarAppearanceChanged()
        }
    }
    var language: AppLanguage {
        get { localization.language }
        set {
            guard language != newValue else { return }
            localization.select(newValue)
            persist(newValue.rawValue, forKey: kAppLanguage)
            notifyMenuBarAppearanceChanged()
        }
    }
    var themePreference = ThemePreference.system.rawValue {
        didSet {
            persist(themePreference, forKey: kThemePreference)
            if !isLoading {
                Task { @MainActor in applyTheme() }
            }
        }
    }
    var sizePreference = SizePreference.medium.rawValue {
        didSet {
            persist(sizePreference, forKey: kSizePreference)
            if !isLoading {
                notificationCenter.post(name: kEquinoxSizePreferenceChanged, object: nil)
            }
        }
    }
    var backgroundStyle = BackgroundStyle.glass.rawValue {
        didSet { persist(backgroundStyle, forKey: kBackgroundStyle) }
    }
    var calendarRowCount: Int = 6 {
        didSet {
            persist(calendarRowCount, forKey: kCalendarNumRows)
            if !isLoading { notifyVisibleGridPreferencesChanged() }
        }
    }
    var showMonthBoundaries = true {
        didSet { persist(showMonthBoundaries, forKey: kShowMonthBoundaries) }
    }
    var agendaHeightRatio = AgendaLayout.defaultHeightRatio {
        didSet {
            let normalized = Self.clampedAgendaHeightRatio(agendaHeightRatio)
            if agendaHeightRatio != normalized {
                agendaHeightRatio = normalized
                return
            }
            persist(agendaHeightRatio, forKey: kAgendaHeightRatio)
        }
    }
    var hasSeenShortcutTip = false { didSet { persist(hasSeenShortcutTip, forKey: kHasSeenShortcutTip) } }

    /// Called when agenda visibility or grid range preferences change (fetch range must refresh).
    var onVisibleGridPreferencesChanged: (() -> Void)?

    init(
        defaults: UserDefaults = .standard,
        notificationCenter: NotificationCenter = .default,
        localization: EquinoxLocalization = EquinoxLocalization()
    ) {
        self.defaults = defaults
        self.notificationCenter = notificationCenter
        self.localization = localization
        defaults.register(defaults: Self.registeredDefaultValues())
        loadFromDefaults()
        isLoading = false
    }

    private func persist(_ value: some Any, forKey key: String) {
        guard !isLoading else { return }
        defaults.set(value, forKey: key)
    }

    private func notifyMenuBarAppearanceChanged() {
        guard !isLoading else { return }
        notificationCenter.post(name: kEquinoxMenuBarAppearanceChanged, object: nil)
    }

    private func notifyVisibleGridPreferencesChanged() {
        onVisibleGridPreferencesChanged?()
    }

    private static func clampedMenuBarIconType(_ value: Int) -> Int {
        min(max(value, MenuBarIconStyle.clampedRange.lowerBound), MenuBarIconStyle.clampedRange.upperBound)
    }

    private static func clampedCalendarNumRows(_ rows: Int) -> Int {
        min(max(rows == 0 ? 6 : rows, 6), 10)
    }

    private static func clampedAgendaHeightRatio(_ ratio: Double) -> Double {
        guard ratio.isFinite, ratio != 0 else { return AgendaLayout.defaultHeightRatio }
        return min(
            max(ratio, AgendaLayout.defaultHeightRatio),
            AgendaLayout.maximumHeightRatio
        )
    }

    @MainActor
    func applyTheme(to application: NSApplication? = NSApp) {
        switch ThemePreference(rawValue: themePreference) ?? .system {
        case .light: application?.appearance = NSAppearance(named: .aqua)
        case .dark: application?.appearance = NSAppearance(named: .darkAqua)
        case .system: application?.appearance = nil
        }
    }

    func resetToDefaults() {
        isLoading = true
        for (key, value) in Self.registeredDefaultValues() {
            defaults.set(value, forKey: key)
        }
        defaults.removeObject(forKey: kClockFormat)
        CalendarSelectionStorage.clearSelection(from: defaults)
        loadFromDefaults()
        isLoading = false
        Task { @MainActor in applyTheme() }
        notificationCenter.post(name: kEquinoxSizePreferenceChanged, object: nil)
        notifyMenuBarAppearanceChanged()
        notifyVisibleGridPreferencesChanged()
    }

    nonisolated static func registeredDefaultValues() -> [String: Any] {
        let cal = Calendar.autoupdatingCurrent
        let weekStart = min(max(cal.firstWeekday - 1, 0), 6)
        return [
            kPanelPinned: false,
            kPinnedPanelVisible: false,
            kShowWeeks: false,
            kHighlightedDOWs: kDefaultHighlightedDOWs,
            kShowAgenda: true,
            kWeekStartDOW: weekStart,
            kShowMonthInIcon: false,
            kShowDayOfWeekInIcon: false,
            kShowEventDots: true,
            kAppLanguage: AppLanguage.system.rawValue,
            kThemePreference: 0,
            kBackgroundStyle: BackgroundStyle.glass.rawValue,
            kSizePreference: SizePreference.medium.rawValue,
            kHideIcon: false,
            kShowLocation: false,
            kShowMonthBoundaries: true,
            kAgendaHeightRatio: AgendaLayout.defaultHeightRatio,
            kHasSeenShortcutTip: false,
            kShowMeetingIndicator: false,
            kMenuBarIconType: 0,
            kShowDaysWithNoEventsInAgenda: false,
            kCalendarNumRows: 6,
        ]
    }

    private func loadFromDefaults() {
        isPinnedPanelVisible = defaults.bool(forKey: kPinnedPanelVisible)
        isPanelPinned = defaults.bool(forKey: kPanelPinned)
        showsAgenda = defaults.bool(forKey: kShowAgenda)
        weekStartWeekday = normalizedInteger(forKey: kWeekStartDOW) { min(max($0, 0), 6) }
        highlightedWeekdays = normalizedInteger(forKey: kHighlightedDOWs) { $0 & 0x7F }
        showWeeks = defaults.bool(forKey: kShowWeeks)
        showEventDots = defaults.bool(forKey: kShowEventDots)
        showLocation = defaults.bool(forKey: kShowLocation)
        showDaysWithNoEvents = defaults.bool(forKey: kShowDaysWithNoEventsInAgenda)
        menuBarIconType = normalizedInteger(forKey: kMenuBarIconType, using: Self.clampedMenuBarIconType)
        showMonthInIcon = defaults.bool(forKey: kShowMonthInIcon)
        showDayOfWeekInIcon = defaults.bool(forKey: kShowDayOfWeekInIcon)
        isIconHidden = defaults.bool(forKey: kHideIcon)
        clockFormat = defaults.string(forKey: kClockFormat)
        showMeetingIndicator = defaults.bool(forKey: kShowMeetingIndicator)
        let storedLanguage = defaults.string(forKey: kAppLanguage) ?? ""
        language = AppLanguage(rawValue: storedLanguage) ?? .system
        if storedLanguage != language.rawValue {
            defaults.set(language.rawValue, forKey: kAppLanguage)
        }
        themePreference = normalizedInteger(forKey: kThemePreference) {
            ThemePreference(rawValue: $0)?.rawValue ?? ThemePreference.system.rawValue
        }
        sizePreference = normalizedInteger(forKey: kSizePreference) {
            SizePreference(rawValue: $0)?.rawValue ?? SizePreference.medium.rawValue
        }
        backgroundStyle = normalizedInteger(forKey: kBackgroundStyle) {
            BackgroundStyle(rawValue: $0)?.rawValue ?? BackgroundStyle.glass.rawValue
        }
        calendarRowCount = normalizedInteger(forKey: kCalendarNumRows, using: Self.clampedCalendarNumRows)
        showMonthBoundaries = defaults.bool(forKey: kShowMonthBoundaries)
        agendaHeightRatio = normalizedDouble(
            forKey: kAgendaHeightRatio,
            using: Self.clampedAgendaHeightRatio
        )
        hasSeenShortcutTip = defaults.bool(forKey: kHasSeenShortcutTip)
    }

    private func normalizedInteger(
        forKey key: String,
        using normalize: (Int) -> Int
    ) -> Int {
        let rawValue = defaults.integer(forKey: key)
        let normalizedValue = normalize(rawValue)
        if rawValue != normalizedValue {
            defaults.set(normalizedValue, forKey: key)
        }
        return normalizedValue
    }

    private func normalizedDouble(
        forKey key: String,
        using normalize: (Double) -> Double
    ) -> Double {
        let rawValue = defaults.double(forKey: key)
        let normalizedValue = normalize(rawValue)
        if rawValue != normalizedValue {
            defaults.set(normalizedValue, forKey: key)
        }
        return normalizedValue
    }

    func isWeekdayHighlighted(_ column: Int, weekStartWeekday: Int) -> Bool {
        let dow = weekdayForColumn(startDOW: weekStartWeekday, col: column)
        return (highlightedWeekdays & (1 << dow)) != 0
    }
}
