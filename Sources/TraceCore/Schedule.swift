import Foundation

/// One event from the user's calendar. Read from the system when it is shown
/// and never stored.
public struct CalendarEntry: Sendable, Equatable {
    public let title: String
    public let start: Date
    public let end: Date
    /// The calendar the event belongs to, e.g. "Work".
    public let calendar: String
    /// The calendar's color as 0xRRGGBB.
    public let color: UInt32?
    public let allDay: Bool

    public init(title: String, start: Date, end: Date, calendar: String, color: UInt32? = nil, allDay: Bool = false) {
        self.title = title
        self.start = start
        self.end = end
        self.calendar = calendar
        self.color = color
        self.allDay = allDay
    }
}

/// What the calendar says about a day, ready to draw beside the lanes.
public struct Schedule: Sendable {
    /// One lane per calendar, in the order of their first event.
    public var rows: [GanttRow] = []
    /// Events with no hours of their own, by title.
    public var allDay: [CalendarEntry] = []

    public init() {}

    public var isEmpty: Bool { rows.isEmpty && allDay.isEmpty }
}

/// A timed event placed in a day's column. Events that overlap share the
/// width: each takes one of `columns` equal parts, counted from `column` 0.
public struct PlacedEntry: Identifiable, Sendable {
    public let entry: CalendarEntry
    /// The event's hours inside the day.
    public let interval: DateInterval
    public let column: Int
    public let columns: Int
    public var id: String { "\(entry.calendar)|\(entry.start.timeIntervalSince1970)|\(entry.title)" }
}

extension Analyzer {
    /// Recorded time per day and tag, by start of day, for the days of
    /// `range` that have any. Does only that, so a year of records is quick.
    public static func dayTotals(_ events: [ActivityEvent], in range: DateInterval, tagger: Tagger,
                                 calendar: Calendar = .current) -> [Date: DayTotal] {
        // The starts of the days, so that a record finds its day without
        // asking the calendar each time.
        var starts: [Date] = []
        var day = calendar.startOfDay(for: range.start)
        while day < range.end {
            starts.append(day)
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        }
        guard let first = starts.first else { return [:] }
        starts.append(day)
        func index(of date: Date) -> Int {
            var i = min(max(0, Int(date.timeIntervalSince(first) / 86_400)), starts.count - 2)
            while i > 0, starts[i] > date { i -= 1 }
            while i < starts.count - 2, starts[i + 1] <= date { i += 1 }
            return i
        }
        var perDay = [[Int64: TimeInterval]](repeating: [:], count: starts.count - 1)
        var tagByID: [Int64: Tag] = [:]
        for e in events {
            guard let span = clip(e, to: range) else { continue }
            let tag = tagger.primary(for: e)
            let id = tag?.id ?? 0
            if let tag, tagByID[id] == nil { tagByID[id] = tag }
            var i = index(of: span.start)
            var cursor = span.start
            while cursor < span.end, i < perDay.count {
                let next = min(span.end, starts[i + 1])
                perDay[i][id, default: 0] += next.timeIntervalSince(cursor)
                cursor = next
                i += 1
            }
        }
        var totals: [Date: DayTotal] = [:]
        for (i, tags) in perDay.enumerated() where !tags.isEmpty {
            let byTag = tags.map { TagTotal(tag: tagByID[$0.key], seconds: $0.value) }.sorted { $0.seconds > $1.seconds }
            totals[starts[i]] = DayTotal(day: starts[i], total: tags.values.reduce(0, +), byTag: byTag)
        }
        return totals
    }

    /// The timed events of `day` side by side where they overlap, the way a
    /// calendar draws them. All-day events are left out.
    public static func place(_ entries: [CalendarEntry], in day: DateInterval) -> [PlacedEntry] {
        let timed = entries.filter { !$0.allDay }
            .compactMap { entry -> (CalendarEntry, DateInterval)? in
                let start = max(entry.start, day.start), end = min(entry.end, day.end)
                return end > start ? (entry, DateInterval(start: start, end: end)) : nil
            }
            .sorted { ($0.1.start, $1.1.end, $0.0.title) < ($1.1.start, $0.1.end, $1.0.title) }
        var placed: [PlacedEntry] = []
        // A group is a run of events chained together by overlaps.
        var group: [(CalendarEntry, DateInterval, Int)] = []
        var ends: [Date] = []       // when each column of the group is free again
        var reach = day.start
        func close() {
            placed += group.map { PlacedEntry(entry: $0.0, interval: $0.1, column: $0.2, columns: ends.count) }
            group = []
            ends = []
        }
        for (entry, interval) in timed {
            if !group.isEmpty, interval.start >= reach { close() }
            let column = ends.firstIndex { $0 <= interval.start } ?? ends.count
            if column == ends.count { ends.append(interval.end) } else { ends[column] = interval.end }
            group.append((entry, interval, column))
            reach = max(reach, interval.end)
        }
        close()
        return placed
    }

    /// The all-day events that touch `day`.
    public static func allDay(_ entries: [CalendarEntry], in day: DateInterval) -> [CalendarEntry] {
        entries.filter { $0.allDay && $0.end > day.start && $0.start < day.end }
            .sorted { ($0.calendar, $0.title) < ($1.calendar, $1.title) }
    }

    /// The timed events of `day` as lanes, one per calendar, and the all-day
    /// events apart. Events are cut to the day; a row's time counts
    /// overlapping events once.
    public static func schedule(_ entries: [CalendarEntry], in day: DateInterval) -> Schedule {
        var schedule = Schedule()
        var order: [String] = []
        var rows: [String: GanttRow] = [:]
        for entry in entries.sorted(by: { ($0.start, $0.title) < ($1.start, $1.title) }) {
            let start = max(entry.start, day.start), end = min(entry.end, day.end)
            guard end > start else { continue }
            if entry.allDay {
                schedule.allDay.append(entry)
                continue
            }
            let key = "calendar-\(entry.calendar)"
            if rows[key] == nil {
                order.append(key)
                rows[key] = GanttRow(id: key, kind: .calendar, label: entry.calendar, tag: nil, bundleID: nil,
                                     seconds: 0, bars: [], tint: entry.color)
            }
            // Bars are told apart by their start: two events that begin
            // together share one bar.
            if let last = rows[key]?.bars.last, last.start == start {
                let index = rows[key]!.bars.count - 1
                rows[key]!.bars[index] = GanttBar(start: start, end: max(last.end, end), tag: nil,
                                                  label: last.label + " / " + entry.title)
            } else {
                rows[key]!.bars.append(GanttBar(start: start, end: end, tag: nil, label: entry.title))
            }
        }
        schedule.rows = order.compactMap { rows[$0] }.map { row in
            var row = row
            var covered: TimeInterval = 0
            var reach = day.start
            for bar in row.bars {
                let from = max(bar.start, reach)
                if bar.end > from { covered += bar.end.timeIntervalSince(from) }
                reach = max(reach, bar.end)
            }
            row.seconds = covered
            return row
        }
        return schedule
    }
}
