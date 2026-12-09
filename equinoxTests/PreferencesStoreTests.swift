import Observation
import XCTest
@testable import EquinoxKit

@MainActor
final class PreferencesStoreTests: XCTestCase {
    func testThemeCanBeAppliedBeforeAnApplicationExists() {
        withIsolatedDefaults { defaults in
            for theme in ThemePreference.allCases {
                defaults.set(theme.rawValue, forKey: kThemePreference)
                let preferences = PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter())
                XCTAssertNoThrow(preferences.applyTheme(to: nil))
            }
        }
    }

    func testShowEventDotsKeyIsLegacyLiteral() {
        XCTAssertEqual(kShowEventDots, "kShowEventDots")
    }

    func testRegisteredDefaultsIncludeEveryPersistedPreferenceKey() {
        let defaults = PreferencesStore.registeredDefaultValues()

        let persistedKeys: [(String, String)] = [
            ("isPanelPinned", kPanelPinned),
            ("isPinnedPanelVisible", kPinnedPanelVisible),
            ("showsAgenda", kShowAgenda),
            ("weekStartWeekday", kWeekStartDOW),
            ("highlightedWeekdays", kHighlightedDOWs),
            ("showWeeks", kShowWeeks),
            ("showEventDots", kShowEventDots),
            ("showLocation", kShowLocation),
            ("showDaysWithNoEvents", kShowDaysWithNoEventsInAgenda),
            ("menuBarIconType", kMenuBarIconType),
            ("showMonthInIcon", kShowMonthInIcon),
            ("showDayOfWeekInIcon", kShowDayOfWeekInIcon),
            ("isIconHidden", kHideIcon),
            ("showMeetingIndicator", kShowMeetingIndicator),
            ("language", kAppLanguage),
            ("themePreference", kThemePreference),
            ("sizePreference", kSizePreference),
            ("backgroundStyle", kBackgroundStyle),
            ("calendarRowCount", kCalendarNumRows),
            ("showMonthBoundaries", kShowMonthBoundaries),
            ("agendaHeightRatio", kAgendaHeightRatio),
            ("hasSeenShortcutTip", kHasSeenShortcutTip),
        ]

        for (property, key) in persistedKeys {
            XCTAssertNotNil(defaults[key], "Missing registered default for PreferencesStore.\(property) (\(key))")
        }

        // clockFormat uses nil as default and is intentionally omitted from registerDefaults.
        XCTAssertNil(defaults[kClockFormat])
    }

    func testRegisteredDefaultValuesMatchInitDefaults() {
        let defaults = PreferencesStore.registeredDefaultValues()
        XCTAssertEqual(defaults[kShowEventDots] as? Bool, true)
        XCTAssertEqual(defaults[kAppLanguage] as? String, AppLanguage.system.rawValue)
        XCTAssertEqual(defaults[kThemePreference] as? Int, ThemePreference.system.rawValue)
        XCTAssertEqual(defaults[kMenuBarIconType] as? Int, MenuBarIconStyle.minimal.rawValue)
        XCTAssertEqual(defaults[kBackgroundStyle] as? Int, BackgroundStyle.glass.rawValue)
        XCTAssertEqual(defaults[kSizePreference] as? Int, SizePreference.medium.rawValue)
        XCTAssertEqual(defaults[kAgendaHeightRatio] as? Double, 0.35)
        XCTAssertEqual(defaults[kCalendarNumRows] as? Int, 6)
    }

    func testMenuBarIconStyleClampingRangeMatchesCaseCount() {
        XCTAssertEqual(MenuBarIconStyle.clampedRange.upperBound, MenuBarIconStyle.allCases.count - 1)
    }

    func testInitializerRegistersAndLoadsDefaultsInIsolatedStore() {
        withIsolatedDefaults { defaults in
            let store = PreferencesStore(defaults: defaults)
            let registered = PreferencesStore.registeredDefaultValues()

            XCTAssertEqual(store.isPanelPinned, registered[kPanelPinned] as? Bool)
            XCTAssertEqual(store.showsAgenda, registered[kShowAgenda] as? Bool)
            XCTAssertEqual(store.weekStartWeekday, registered[kWeekStartDOW] as? Int)
            XCTAssertEqual(store.highlightedWeekdays, registered[kHighlightedDOWs] as? Int)
            XCTAssertEqual(store.language, .system)
            XCTAssertEqual(store.themePreference, ThemePreference.system.rawValue)
            XCTAssertEqual(store.sizePreference, SizePreference.medium.rawValue)
            XCTAssertEqual(store.backgroundStyle, BackgroundStyle.glass.rawValue)
        }
    }

    func testPropertyChangesPersistAcrossRelaunch() {
        withIsolatedDefaults { defaults in
            let store = PreferencesStore(defaults: defaults)

            store.showLocation = true
            store.calendarRowCount = 9
            store.clockFormat = "HH:mm"
            store.language = .english

            XCTAssertTrue(defaults.bool(forKey: kShowLocation))
            XCTAssertEqual(defaults.integer(forKey: kCalendarNumRows), 9)
            XCTAssertEqual(defaults.string(forKey: kClockFormat), "HH:mm")
            XCTAssertEqual(defaults.string(forKey: kAppLanguage), "en")

            let reloaded = PreferencesStore(defaults: defaults)
            XCTAssertTrue(reloaded.showLocation)
            XCTAssertEqual(reloaded.calendarRowCount, 9)
            XCTAssertEqual(reloaded.clockFormat, "HH:mm")
            XCTAssertEqual(reloaded.language, .english)
        }
    }

    func testInvalidLanguageFallsBackToSystemAndResetRestoresIt() {
        withIsolatedDefaults { defaults in
            defaults.set("unknown", forKey: kAppLanguage)
            let store = PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter())
            XCTAssertEqual(store.language, .system)
            XCTAssertEqual(defaults.string(forKey: kAppLanguage), "system")
            store.language = .russian
            XCTAssertEqual(PreferencesStore(defaults: defaults).language, .russian)
            store.resetToDefaults()
            XCTAssertEqual(store.language, .system)
            XCTAssertEqual(PreferencesStore(defaults: defaults).language, .system)
        }
    }

    func testLanguagePreservesRegionAndClockAndDoesNotChangeEventDates() throws {
        let system = Locale(identifier: "ru_RU")
        let english = AppLanguage.english.locale(matching: system)
        XCTAssertEqual(english.language.languageCode, .english)
        XCTAssertEqual(english.region, system.region)
        XCTAssertEqual(english.hourCycle, system.hourCycle)

        let preferred = try XCTUnwrap(Bundle.equinoxResources.preferredLocalizations.first)
        let otherLocale = Locale(identifier: preferred == "en" ? "ru_RU" : "en_US")
        let automatic = AppLanguage.system.locale(matching: otherLocale)
        XCTAssertEqual(automatic.language.languageCode?.identifier, preferred)
        XCTAssertEqual(automatic.region, otherLocale.region)
        XCTAssertEqual(automatic.hourCycle, otherLocale.hourCycle)

        let context = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        defer { context.cleanUp() }
        let state = context.appState
        let calendar = state.calendar
        let grid = state.events.visibleGridDates
        for language in [AppLanguage.english, .russian, .system] {
            state.preferences.language = language
            XCTAssertEqual(state.calendar, calendar)
            XCTAssertEqual(state.displayCalendar.timeZone, calendar.timeZone)
            XCTAssertEqual(state.events.visibleGridDates, grid)
            XCTAssertEqual(state.displayCalendar.locale?.language.languageCode?.identifier,
                           language == .system ? preferred : language.rawValue)
        }
    }

    func testLanguageSwitchUpdatesExistingLabelsAndFormatters() {
        let original = EquinoxLocalization.shared.language
        defer { EquinoxLocalization.shared.select(original) }
        withIsolatedDefaults { defaults in
            let store = PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter(), localization: .shared)
            let date = CalendarDate(year: 2026, monthIndex: 11, day: 8)
            let provider = MeetingProviderRegistry.match(for: URL(string: "https://meet.jit.si/room")!)
            XCTAssertIdentical(Bundle.equinox, Bundle.equinoxResources)
            store.language = .russian
            XCTAssertEqual(String(localized: "General", bundle: .equinox), "Основные")
            XCTAssertEqual(EquinoxFormatters.eventCount(21), "21 событие")
            XCTAssertTrue(EquinoxFormatters.fullDate(date).contains("декабря"))
            XCTAssertEqual(provider?.displayName, "Видеозвонок")
            XCTAssertTrue(SettingsSearchFilter.matches(searchText: "английский", keywords: "English"))
            let russianWeekdays = EquinoxFormatters.weekdaySymbols()
            XCTAssertEqual(Set(russianWeekdays).count, 7)

            let changed = expectation(description: "Localized strings invalidate their SwiftUI readers")
            let label = withObservationTracking {
                String(localized: "Language", bundle: .equinox)
            } onChange: {
                changed.fulfill()
            }
            XCTAssertEqual(label, "Язык")
            store.language = .english
            wait(for: [changed], timeout: 1)
            XCTAssertEqual(String(localized: "Language", bundle: .equinox), "Language")
            XCTAssertEqual(EquinoxFormatters.eventCount(1), "1 event")
            XCTAssertEqual(EquinoxFormatters.eventCount(21), "21 events")
            XCTAssertTrue(EquinoxFormatters.fullDate(date).contains("December"))
            let englishWeekdays = EquinoxFormatters.weekdaySymbols()
            XCTAssertEqual(Set(englishWeekdays).count, 7, "Tuesday and Thursday, Saturday and Sunday need distinct headings")
            XCTAssertNotEqual(englishWeekdays, russianWeekdays)
            XCTAssertEqual(provider?.displayName, "Video call")
            XCTAssertEqual(CalendarStoreError.emptyTitle.localizedDescription, "Enter an event title.")
            XCTAssertNotNil(Bundle.equinoxResources.url(forResource: "Licenses", withExtension: "txt"))
            store.language = .system
            XCTAssertIdentical(Bundle.equinox, Bundle.equinoxResources)
            XCTAssertEqual(EquinoxFormatters.appLocale.language.languageCode?.identifier,
                           Bundle.equinoxResources.preferredLocalizations.first)
            XCTAssertEqual(EquinoxFormatters.appLocale.region, Locale.autoupdatingCurrent.region)
        }
    }

    func testInitializerNormalizesAndWritesBackConstrainedValues() {
        withIsolatedDefaults { defaults in
            defaults.set(-4, forKey: kWeekStartDOW)
            defaults.set(0x1FF, forKey: kHighlightedDOWs)
            defaults.set(99, forKey: kThemePreference)
            defaults.set(99, forKey: kSizePreference)
            defaults.set(99, forKey: kBackgroundStyle)
            defaults.set(99, forKey: kMenuBarIconType)
            defaults.set(2, forKey: kCalendarNumRows)
            defaults.set(0.9, forKey: kAgendaHeightRatio)

            let store = PreferencesStore(defaults: defaults)

            let expectedValues: [(String, Int, Int)] = [
                (kWeekStartDOW, store.weekStartWeekday, 0),
                (kHighlightedDOWs, store.highlightedWeekdays, 0x7F),
                (kThemePreference, store.themePreference, ThemePreference.system.rawValue),
                (kSizePreference, store.sizePreference, SizePreference.medium.rawValue),
                (kBackgroundStyle, store.backgroundStyle, BackgroundStyle.glass.rawValue),
                (kMenuBarIconType, store.menuBarIconType, MenuBarIconStyle.clampedRange.upperBound),
                (kCalendarNumRows, store.calendarRowCount, 6),
            ]
            for (key, actual, expected) in expectedValues {
                XCTAssertEqual(actual, expected, "Unexpected normalized value for \(key)")
                XCTAssertEqual(defaults.integer(forKey: key), expected, "Did not write back \(key)")
            }
            XCTAssertEqual(store.agendaHeightRatio, 0.65)
            XCTAssertEqual(defaults.double(forKey: kAgendaHeightRatio), 0.65)
        }
    }

    func testLegacyAgendaDayCountMigratesToVisibility() {
        withIsolatedDefaults { defaults in
            defaults.set(0, forKey: kShowAgenda)
            XCTAssertFalse(PreferencesStore(defaults: defaults).showsAgenda)
        }
        withIsolatedDefaults { defaults in
            defaults.set(7, forKey: kShowAgenda)
            XCTAssertTrue(PreferencesStore(defaults: defaults).showsAgenda)
        }
    }

    func testHighlightedWeekdaysFollowCalendarColumnsAfterChangingWeekStart() {
        withIsolatedDefaults { defaults in
            let store = PreferencesStore(defaults: defaults)
            // Sunday is bit 0; the same Saturday/Sunday selection must move
            // with the displayed week, including a Saturday-first calendar.
            let cases: [(mask: Int, weekStart: Int, columns: Set<Int>)] = [
                (0, 0, []), (127, 1, Set(0..<7)),
                (65, 0, [0, 6]), (65, 1, [5, 6]), (65, 6, [0, 1]),
                (10, 1, [0, 2]), // Monday and Wednesday, Monday first.
            ]
            for testCase in cases {
                store.highlightedWeekdays = testCase.mask
                for column in 0..<7 {
                    XCTAssertEqual(
                        store.isWeekdayHighlighted(column, weekStartWeekday: testCase.weekStart),
                        testCase.columns.contains(column),
                        "mask=\(testCase.mask), weekStart=\(testCase.weekStart), column=\(column)"
                    )
                }
            }
        }
    }

    func testZeroAndNonFiniteAgendaRatioUseSafeDefault() {
        for invalidValue in [0, Double.nan, Double.infinity] {
            withIsolatedDefaults { defaults in
                defaults.set(invalidValue, forKey: kAgendaHeightRatio)
                let store = PreferencesStore(defaults: defaults)

                XCTAssertEqual(store.agendaHeightRatio, 0.35)
                XCTAssertEqual(defaults.double(forKey: kAgendaHeightRatio), 0.35)
            }
        }
    }

    func testLegacyCompactAgendaHeightMigratesToStandardAndPersists() {
        withIsolatedDefaults { defaults in
            defaults.set(0.15, forKey: kAgendaHeightRatio)
            let store = PreferencesStore(defaults: defaults)
            XCTAssertEqual(store.agendaHeightRatio, AgendaLayout.defaultHeightRatio)
            XCTAssertEqual(defaults.double(forKey: kAgendaHeightRatio), AgendaLayout.defaultHeightRatio)

            store.agendaHeightRatio = 0.2
            XCTAssertEqual(store.agendaHeightRatio, AgendaLayout.defaultHeightRatio)
            XCTAssertEqual(defaults.double(forKey: kAgendaHeightRatio), AgendaLayout.defaultHeightRatio)
        }
    }

    func testRuntimeAgendaHeightNormalizationPersistsAcrossRelaunch() {
        for invalidValue in [0.2, 0.9, Double.nan, Double.infinity] {
            withIsolatedDefaults { defaults in
                let store = PreferencesStore(defaults: defaults)
                store.agendaHeightRatio = 0.5
                store.agendaHeightRatio = invalidValue
                let expected = invalidValue == 0.9
                    ? AgendaLayout.maximumHeightRatio : AgendaLayout.defaultHeightRatio
                XCTAssertEqual(store.agendaHeightRatio, expected)
                XCTAssertEqual(defaults.double(forKey: kAgendaHeightRatio), expected)
                XCTAssertEqual(PreferencesStore(defaults: defaults).agendaHeightRatio, expected)
            }
        }
    }

    func testResetUsesInjectedDefaultsAndClearsInjectedCalendarSelection() {
        let standardSelection = CalendarSelectionStorage.loadSelectedIDs()

        withIsolatedDefaults { defaults in
            let store = PreferencesStore(defaults: defaults)
            store.showLocation = true
            store.clockFormat = "HH:mm"
            CalendarSelectionStorage.saveSelectedIDs(["isolated-calendar"], to: defaults)

            store.resetToDefaults()

            XCTAssertFalse(store.showLocation)
            XCTAssertNil(store.clockFormat)
            XCTAssertNil(CalendarSelectionStorage.loadSelectedIDs(from: defaults))
            XCTAssertEqual(CalendarSelectionStorage.loadSelectedIDs(), standardSelection)
        }
    }

    func testInitializationAndMutationsPostExactNotificationCounts() {
        withIsolatedDefaults { defaults in
            let center = NotificationCenter()
            let counter = NotificationCounter()
            let sizeObserver = center.addObserver(
                forName: kEquinoxSizePreferenceChanged,
                object: nil,
                queue: nil
            ) { _ in counter.incrementSize() }
            let menuObserver = center.addObserver(
                forName: kEquinoxMenuBarAppearanceChanged,
                object: nil,
                queue: nil
            ) { _ in counter.incrementMenu() }
            defer {
                center.removeObserver(sizeObserver)
                center.removeObserver(menuObserver)
            }

            let store = PreferencesStore(defaults: defaults, notificationCenter: center)
            XCTAssertEqual(counter.counts, .init(size: 0, menu: 0))

            store.sizePreference = SizePreference.large.rawValue
            store.showMonthInIcon = true
            XCTAssertEqual(counter.counts, .init(size: 1, menu: 1))

            store.language = .english
            store.language = .english
            XCTAssertEqual(counter.counts, .init(size: 1, menu: 2))

            store.resetToDefaults()
            XCTAssertEqual(counter.counts, .init(size: 2, menu: 3))
        }
    }

    func testResetNotifiesVisibleGridOwnerAfterLoadingDefaults() {
        withIsolatedDefaults { defaults in
            let store = PreferencesStore(defaults: defaults)
            var updateCount = 0
            store.onVisibleGridPreferencesChanged = { updateCount += 1 }
            store.weekStartWeekday = (store.weekStartWeekday + 1) % 7
            XCTAssertEqual(updateCount, 1)
            store.showsAgenda.toggle()
            XCTAssertEqual(updateCount, 2)

            store.resetToDefaults()

            XCTAssertEqual(updateCount, 3)
        }
    }

    private func withIsolatedDefaults(_ body: (UserDefaults) -> Void) {
        let suiteName = "PreferencesStoreTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Could not create isolated UserDefaults suite")
        }
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults)
    }
}

private final class NotificationCounter: @unchecked Sendable {
    struct Counts: Equatable {
        let size: Int
        let menu: Int
    }

    private let lock = NSLock()
    private var sizeCount = 0
    private var menuCount = 0

    var counts: Counts {
        lock.withLock { Counts(size: sizeCount, menu: menuCount) }
    }

    func incrementSize() {
        lock.withLock { sizeCount += 1 }
    }

    func incrementMenu() {
        lock.withLock { menuCount += 1 }
    }
}
