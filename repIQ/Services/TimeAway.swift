import Foundation

/// Has the lifter been away from this workout day long enough to ask how to
/// come back? Pure, so it can be reasoned about without a database.
///
/// "Long enough" is relative to the lifter's own rhythm for the day, not a
/// fixed number: a day normally trained weekly asks after two weeks, one
/// trained twice a week asks after about ten days. Either way it's one missed
/// week of training on top of the usual gap.
enum TimeAway {
    /// One missed week on top of the usual gap.
    static let graceDays = 7
    /// Used until there are enough sessions to measure a rhythm.
    static let defaultRhythmDays = 7

    /// Days since the day was last trained, when that's past the threshold;
    /// nil otherwise (including a backdated session older than the last one).
    /// `sessionDates` are this day's completed sessions, newest first.
    static func daysAway(sessionDates: [Date], startingAt start: Date, calendar: Calendar = .current) -> Int? {
        guard let last = sessionDates.first else { return nil }
        let gap = days(from: last, to: start, calendar: calendar)
        guard gap >= rhythmDays(sessionDates, calendar: calendar) + graceDays else { return nil }
        return gap
    }

    /// The median gap between this day's recent sessions, kept between two
    /// days and two weeks so one odd interval can't make it absurd.
    static func rhythmDays(_ sessionDates: [Date], calendar: Calendar = .current) -> Int {
        let sorted = sessionDates.sorted(by: >)
        let intervals = zip(sorted, sorted.dropFirst())
            .map { days(from: $0.1, to: $0.0, calendar: calendar) }
            .filter { $0 > 0 }
            .sorted()
        guard !intervals.isEmpty else { return defaultRhythmDays }
        let median = intervals[intervals.count / 2]
        return min(max(median, 2), 14)
    }

    private static func days(from: Date, to: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }
}
