import Foundation

/// NYSE recurring rules shared with mission-control/lib/marketCalendar.ts.
/// Use ET calendar components for dates, including on devices in other time zones.
public struct ExchangeSession: Sendable {
    public let isTradingDay: Bool
    public let isEarlyClose: Bool
    public let open: Date
    public let close: Date
    public var deadline: Date { close.addingTimeInterval(-40 * 60) }
    public var cutoff: String { isEarlyClose ? "12:20 PM ET" : "3:20 PM ET" }
    public var shortTime: String { isEarlyClose ? "12:20" : "3:20" }

    public init(_ date: Date) {
        let cal = SessionPhaseEngine.cal
        let parts = cal.dateComponents([.year, .month, .day, .weekday], from: date)
        let year = parts.year ?? 0, month = parts.month ?? 0, day = parts.day ?? 0, weekday = parts.weekday ?? 0
        let monday = weekday == 2, friday = weekday == 6
        func observed(_ d: Int) -> Bool { day == d || (day == d - 1 && friday) || (day == d + 1 && monday) }
        let holiday: Bool
        switch month {
        case 1: holiday = day == 1 || (day == 2 && monday) || (monday && (15...21).contains(day))
        case 2: holiday = monday && (15...21).contains(day)
        case 3, 4:
            let sunday = cal.date(byAdding: .day, value: 2, to: date) ?? date
            holiday = friday && Self.isEaster(sunday, year: year, calendar: cal)
        case 5: holiday = monday && day >= 25
        case 6: holiday = year >= 2022 && observed(19)
        case 7: holiday = observed(4)
        case 9: holiday = monday && day <= 7
        case 11: holiday = weekday == 5 && (22...28).contains(day)
        case 12: holiday = observed(25)
        default: holiday = false
        }
        isTradingDay = (2...6).contains(weekday) && !holiday
        isEarlyClose = isTradingDay && ((month == 7 && day == 3) || (month == 12 && day == 24)
            || (month == 11 && friday && (23...29).contains(day)))
        open = cal.date(bySettingHour: 9, minute: 30, second: 0, of: date) ?? date
        close = cal.date(bySettingHour: isEarlyClose ? 13 : 16, minute: 0, second: 0, of: date) ?? date
    }

    public static func currentOrNext(at date: Date) -> Self {
        let session = Self(date)
        return session.isTradingDay ? session : Self(CloseoutClock.nextOpen(after: date))
    }

    /// Most recent session that has opened: today from 9:30 ET, else the prior trading day.
    static func latestOpened(at now: Date) -> Self {
        var session = Self(now)
        while !session.isTradingDay || session.open > now {
            guard let day = SessionPhaseEngine.cal.date(byAdding: .day, value: -1, to: session.open) else { break }
            session = Self(day)
        }
        return session
    }

    /// Matches robinhoodSyncPillar in mission-control/lib/aiFleet.ts, except that a sync time in the future is red here.
    public static func syncLevel(at stamp: Date?, now: Date, allowOpeningGrace: Bool = true) -> HealthLevel {
        guard let stamp, stamp <= now else { return .red }
        let session = latestOpened(at: now)
        let active = now < session.close
        let tolerance = AiFleetLogic.robinhoodStaleMinutes * 60
        if stamp >= session.open {
            // The day's last push normally lands before the close (about 3:16 PM), so allow twice as long once it is over.
            let age = (active ? now : session.close).timeIntervalSince(stamp)
            return age > 4 * tolerance ? .red : (age > (active ? tolerance : 2 * tolerance) ? .amber : .green)
        }
        // Nothing has arrived since this session opened. One missed session is a warning, two are a failure.
        guard stamp >= latestOpened(at: session.open.addingTimeInterval(-1)).open else { return .red }
        guard active else { return .amber }
        let sinceOpen = now.timeIntervalSince(session.open)
        if allowOpeningGrace && sinceOpen <= tolerance { return .green }
        return sinceOpen <= 4 * tolerance ? .amber : .red
    }

    // Gregorian computus, used to locate Good Friday.
    private static func isEaster(_ date: Date, year: Int, calendar: Calendar) -> Bool {
        let a = year % 19, b = year / 100, c = year % 100
        let h = (19 * a + b - b / 4 - (8 * b + 13) / 25 + 15) % 30
        let l = (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7
        let n = h + l - 7 * ((a + 11 * h + 22 * l) / 451) + 114
        return calendar.component(.month, from: date) == n / 31 && calendar.component(.day, from: date) == n % 31 + 1
    }
}
