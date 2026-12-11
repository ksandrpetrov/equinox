import Foundation

/// One uninterrupted visit to a local date. The same civil date can have two visits.
struct CivilDaySegment {
    let dayStart: Date
    let start: Date
    let end: Date
    let bordersDateRollback: Bool
}

extension Calendar {
    /// Calendar used for Equinox civil-date arithmetic.
    ///
    /// `CalendarDate` is a proleptic Gregorian value (12 months, Gregorian leap-year rules),
    /// so using the user's preferred calendar identifier can make otherwise valid dates invalid
    /// (for example, Japanese year 8 or Hebrew month 13). Locale and time zone still follow the
    /// system so formatting and local day boundaries remain current.
    static func equinoxGregorian(
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timeZone
        return calendar
    }

    /// Foundation's same-day comparison uses a continuous interval and can disagree
    /// in either direction when a rollback brings back the previous calendar date.
    func isSameCivilDay(_ first: Date, _ second: Date) -> Bool {
        startOfDay(for: first) == startOfDay(for: second)
    }

    /// A rollback can revisit the previous date only if it takes the clock
    /// back by more than the time elapsed since the first midnight.
    func repeatedSegment(afterMidnight midnight: Date) -> CivilDaySegment? {
        let zone = timeZone
        guard let transition = zone.nextDaylightSavingTimeTransition(after: midnight) else { return nil }
        let setback = zone.secondsFromGMT(for: midnight) - zone.secondsFromGMT(for: transition)
        guard transition.timeIntervalSince(midnight) < TimeInterval(setback) else { return nil }
        return equinoxDaySegment(for: transition)
    }

    func equinoxDaySegment(for instant: Date) -> CivilDaySegment? {
        guard let day = dateInterval(of: .day, for: instant) else { return nil }
        let zone = timeZone
        let offset = zone.secondsFromGMT(for: day.start)
        if instant < day.end, offset == zone.secondsFromGMT(for: day.end) {
            return CivilDaySegment(dayStart: day.start, start: day.start, end: day.end, bordersDateRollback: false)
        }

        // After a forward jump across midnight Foundation can end the day too late.
        // After a rollback its end can precede the instant, even by a whole date.
        var end = startOfDay(for: day.end)
        if instant >= end {
            let repeatedSeconds = zone.secondsFromGMT(for: end) - zone.secondsFromGMT(for: instant)
            let followingDate = CalendarDate(date: instant, calendar: self).addingDays(1).date(in: self)
            end = max(followingDate, end.addingTimeInterval(Double(repeatedSeconds)))
        }
        guard end > instant else { return nil }
        guard offset > zone.secondsFromGMT(for: end),
              let rollback = zone.nextDaylightSavingTimeTransition(after: day.start), rollback < end,
              CalendarDate(date: rollback, calendar: self) < CalendarDate(date: rollback.addingTimeInterval(-1), calendar: self)
        else { return CivilDaySegment(dayStart: day.start, start: day.start, end: end, bordersDateRollback: false) }

        if instant < rollback {
            return CivilDaySegment(dayStart: day.start, start: day.start, end: rollback, bordersDateRollback: true)
        }
        let repeatedMidnight = day.start.addingTimeInterval(TimeInterval(offset - zone.secondsFromGMT(for: rollback)))
        return CivilDaySegment(dayStart: day.start, start: max(rollback, repeatedMidnight), end: end, bordersDateRollback: true)
    }
}

struct CalendarDate: Equatable, Hashable, Sendable {
    let year: Int
    let monthIndex: Int
    let day: Int
    let julian: Int

    static let minYear = 1583
    static let maxYear = 3333
    static let minimumSupported = CalendarDate(year: minYear, monthIndex: 0, day: 1)
    static let maximumSupported = CalendarDate(year: maxYear, monthIndex: 11, day: 31)

    init(year: Int, monthIndex: Int, day: Int) {
        self.year = year
        self.monthIndex = monthIndex
        self.day = day
        self.julian = Self.makeJulian(year: year, monthIndex: monthIndex, day: day)
    }

    init(julian: Int) {
        let gregorian = Self.makeGregorian(julian: julian)
        self = gregorian
    }

    init(date: Date, calendar: Calendar) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(
            year: components.year ?? Self.minYear,
            monthIndex: (components.month ?? 1) - 1,
            day: components.day ?? 1
        )
    }

    static func today(calendar: Calendar) -> CalendarDate {
        CalendarDate(date: Date(), calendar: calendar)
    }

    /// Navigation uses civil dates. Writing a local event additionally requires
    /// that the time zone actually reached that date (Apia skipped 2011-12-30).
    func exists(in calendar: Calendar) -> Bool {
        guard isValid, let resolved = calendar.date(from: midnightComponents) else { return false }
        return CalendarDate(date: resolved, calendar: calendar) == self
    }

    /// Counts distinct local dates from this existing day through the inclusive end.
    func existingDayCount(through last: Self, in calendar: Calendar) -> Int {
        guard last > self else { return last == self ? 1 : 0 }
        var count = last.compare(self) + 1
        let end = last.date(in: calendar)
        var cursor = date(in: calendar)
        // A date-line change can skip a whole date. A repeated date already has
        // one civil label, regardless of how many hours were spent there.
        while let change = calendar.timeZone.nextDaylightSavingTimeTransition(after: cursor), change <= end {
            let before = Self(date: change.addingTimeInterval(-1), calendar: calendar)
            let after = Self(date: change, calendar: calendar)
            let firstMissing = max(self, before.addingDays(1))
            let pastMissing = min(last.addingDays(1), after)
            count -= max(0, pastMissing.compare(firstMissing))
            cursor = change
        }
        return count
    }

    func date(in calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.date(from: midnightComponents)!)
    }

    private var midnightComponents: DateComponents {
        DateComponents(era: 1, year: year, month: monthIndex + 1, day: day,
                       hour: 0, minute: 0, second: 0, nanosecond: 0)
    }

    func addingDays(_ days: Int) -> CalendarDate {
        CalendarDate(julian: julian + days)
    }

    func addingMonths(_ months: Int) -> CalendarDate {
        var newYear = year + months / 12
        var newMonth = monthIndex + months % 12
        if newMonth > 11 {
            newMonth -= 12
            newYear += 1
        } else if newMonth < 0 {
            newMonth += 12
            newYear -= 1
        }
        return CalendarDate(year: newYear, monthIndex: newMonth, day: 1)
    }

    /// Shifts by calendar months while keeping the day-of-month, clamping to the target month's length.
    func addingMonthsPreservingDay(_ months: Int) -> CalendarDate {
        // Civil dates in the grid exist independently of time-zone transitions.
        // Converting through Date would normalize skipped days (Apia 2011-12-30).
        let month = addingMonths(months)
        return CalendarDate(
            year: month.year,
            monthIndex: month.monthIndex,
            day: min(day, Self.daysInMonth(year: month.year, monthIndex: month.monthIndex))
        )
    }

    func compare(_ other: CalendarDate) -> Int {
        julian - other.julian
    }

    func isSameCalendarDay(as other: CalendarDate) -> Bool {
        compare(other) == 0
    }

    var isValid: Bool {
        year >= Self.minYear &&
            year <= Self.maxYear &&
            monthIndex >= 0 &&
            monthIndex <= 11 &&
            day >= 1 &&
            day <= Self.daysInMonth(year: year, monthIndex: monthIndex)
    }

    static func isLeapYear(_ year: Int) -> Bool {
        (year % 4) == 0 && ((year % 100) != 0 || (year % 400) == 0)
    }

    static func daysInMonth(year: Int, monthIndex: Int) -> Int {
        (monthIndex == 1 && isLeapYear(year)) ? 29 : kDaysInMonth[monthIndex]
    }

    static func weeksInYear(_ year: Int) -> Int {
        let januaryFirstISOWeekday = isoWeekday(year: year, monthIndex: 0, day: 1)
        if januaryFirstISOWeekday == 4 || (januaryFirstISOWeekday == 3 && isLeapYear(year)) {
            return 53
        }
        return 52
    }

    static func weekOfYear(year: Int, monthIndex: Int, day: Int) -> Int {
        var dayOfYear = kMonthDaysSoFar[monthIndex] + day
        if monthIndex > 1 && isLeapYear(year) {
            dayOfYear += 1
        }
        let weekday = isoWeekday(year: year, monthIndex: monthIndex, day: day)
        let week = (dayOfYear - weekday + 10) / 7
        if week > weeksInYear(year) {
            return 1
        }
        if week < 1 {
            return weeksInYear(year - 1)
        }
        return week
    }

    private static func isoWeekday(year: Int, monthIndex: Int, day: Int) -> Int {
        // `makeJulian % 7` is Monday-based for the proleptic Gregorian calendar.
        makeJulian(year: year, monthIndex: monthIndex, day: day) % 7 + 1
    }

    static func makeJulian(year: Int, monthIndex: Int, day: Int) -> Int {
        var m = monthIndex + 1
        var y = year
        if m > 2 {
            m -= 3
        } else {
            m += 9
            y -= 1
        }
        let c = y / 100
        let ya = y - 100 * c
        return 146097 * c / 4 + 1461 * ya / 4 + (153 * m + 2) / 5 + day + 1721119
    }

    static func makeGregorian(julian: Int) -> CalendarDate {
        var j = julian
        j -= 1721119
        var y = (4 * j - 1) / 146097
        j = 4 * j - 1 - 146097 * y
        var d = j / 4
        j = (4 * d + 3) / 1461
        d = 4 * d + 3 - 1461 * j
        d = (d + 4) / 4
        var m = (5 * d - 3) / 153
        d = 5 * d - 3 - 153 * m
        d = (d + 5) / 5
        y = 100 * y + j
        if m < 10 {
            m += 3
        } else {
            m -= 9
            y += 1
        }
        m -= 1
        return CalendarDate(year: y, monthIndex: m, day: d, julian: julian)
    }

    private init(year: Int, monthIndex: Int, day: Int, julian: Int) {
        self.year = year
        self.monthIndex = monthIndex
        self.day = day
        self.julian = julian
    }
}

private let kDaysInMonth: [Int] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
private let kMonthDaysSoFar: [Int] = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]

extension CalendarDate: Comparable {
    static func < (lhs: CalendarDate, rhs: CalendarDate) -> Bool {
        lhs.compare(rhs) < 0
    }
}
