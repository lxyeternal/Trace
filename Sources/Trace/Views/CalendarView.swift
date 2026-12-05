import AppKit
import SwiftUI
import TraceCore

/// A calendar of the plan and of what happened: the events of the calendars
/// on this Mac beside the recorded time, by day, week, month or year.
struct CalendarView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        GeometryReader { geo in
            // The page does not scroll as a whole: the hours do, inside the card.
            let margin: CGFloat = geo.size.width < 860 ? 24 : 32
            VStack(alignment: .leading, spacing: 14) {
                header
                if !model.hasCalendar { AccessBanner() }
                Group {
                    switch model.calendarMode {
                    case .day: HourGrid(days: [model.calendarInterval.start])
                    case .week: HourGrid(days: CalendarMath.days(in: model.calendarInterval))
                    case .month: MonthGrid()
                    case .year: YearGrid()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // Swapping a whole grid is not something to animate: the
                // segmented control's own animation would drag it along.
                .transaction { $0.animation = nil }
            }
            .padding(EdgeInsets(top: WindowMetrics.pageTopInset, leading: margin, bottom: 24, trailing: margin))
            .environment(\.pageWidth, geo.size.width - margin * 2)
        }
    }

    private var header: some View {
        PageHeader(title: L("Calendar"), subtitle: subtitle,
                   pill: model.calendarMode == .day && model.calendarShowsNow ? L("Today") : "") {
            HStack(spacing: 4) {
                IconButton(symbol: "chevron.left", label: L("Earlier")) { model.shiftCalendar(-1) }
                IconButton(symbol: "chevron.right", label: L("Later")) { model.shiftCalendar(1) }
            }
        } trailing: {
            HStack(spacing: 10) {
                Button(L("Today")) { model.calendarGoToToday() }
                    .buttonStyle(.trBordered)
                    .fixedSize()
                    .disabled(model.calendarShowsNow)
                    .opacity(model.calendarShowsNow ? 0.5 : 1)
                Segmented(options: [(CalendarMode.day, L("Day")), (.week, L("Week")), (.month, L("Month")), (.year, L("Year"))],
                          selection: $model.calendarMode)
                    .fixedSize()
                IconButton(symbol: "calendar.badge.plus", label: L("Add or change events in the Calendar app")) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
                }
            }
        }
    }

    private var subtitle: String {
        let interval = model.calendarInterval
        switch model.calendarMode {
        case .day: return Fmt.day(interval.start)
        case .week: return "\(Fmt.monthDay(interval.start)) – \(Fmt.monthDay(interval.end.addingTimeInterval(-1)))"
        case .month: return Fmt.month(interval.start)
        case .year: return Fmt.year(interval.start)
        }
    }
}

/// Dates for the grids.
private enum CalendarMath {
    static var calendar: Calendar { Calendar.current }

    static func interval(of day: Date) -> DateInterval {
        DateInterval(start: day, end: calendar.date(byAdding: .day, value: 1, to: day) ?? day + 86_400)
    }

    /// The start of each day in `interval`.
    static func days(in interval: DateInterval) -> [Date] {
        var days: [Date] = []
        var day = calendar.startOfDay(for: interval.start)
        while day < interval.end {
            days.append(day)
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day + 86_400
        }
        return days
    }

    /// Short weekday names in the order the calendar lists them.
    static var weekdays: [String] {
        let f = DateFormatter()
        f.locale = L10n.locale
        let names = f.shortStandaloneWeekdaySymbols ?? []
        let first = calendar.firstWeekday - 1
        return names.indices.map { names[($0 + first) % names.count] }
    }

    static func monthName(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        let names = f.standaloneMonthSymbols ?? []
        let index = calendar.component(.month, from: date) - 1
        return names.indices.contains(index) ? names[index] : Fmt.month(date)
    }

    /// How many empty cells come before the first day of a month.
    static func lead(_ monthStart: Date) -> Int {
        (calendar.component(.weekday, from: monthStart) - calendar.firstWeekday + 7) % 7
    }
}

private func eventColor(_ entry: CalendarEntry) -> Color {
    entry.color.map(Color.init(rgb:)) ?? Theme.muted
}

/// Shown until the calendar is switched on. The page still works without it:
/// it then shows the recorded time alone.
private struct AccessBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Card(padding: .hv(16, 12)) {
            HStack(spacing: 12) {
                Image(systemName: "calendar").font(.system(size: 18)).foregroundStyle(Theme.accent)
                    .frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Your plan beside what you did")).fontWeight(.semibold)
                    Text(model.calendarDenied
                         ? L("Trace is not allowed to read calendars. Allow it in System Settings, under Privacy & Security.")
                         : L("Show the events of the calendars on this Mac: iCloud, Google, Outlook and other accounts. Read only; nothing is stored."))
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if model.calendarDenied {
                    Button(L("Open System Settings")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.trBordered)
                } else {
                    Button(L("Show my calendar")) { model.setShowsCalendar(true) }
                        .buttonStyle(.trProminent)
                        .disabled(model.isDemo)
                }
            }
        }
    }
}

// MARK: Day and week

/// The 24 hours from top to bottom. One day shows the plan and what
/// happened in two columns; a week shows seven days side by side.
private struct HourGrid: View {
    @EnvironmentObject private var model: AppModel
    let days: [Date]

    private let hourHeight: CGFloat = 48
    private let gutter: CGFloat = 54
    private var single: Bool { days.count == 1 }

    struct Column: Identifiable {
        let day: DateInterval
        let placed: [PlacedEntry]
        let allDay: [CalendarEntry]
        let blocks: [Block]
        var id: Date { day.start }
        var planned: TimeInterval {
            // Overlapping events count once.
            var total: TimeInterval = 0
            var reach = day.start
            for item in placed.sorted(by: { $0.interval.start < $1.interval.start }) {
                let from = max(item.interval.start, reach)
                if item.interval.end > from { total += item.interval.end.timeIntervalSince(from) }
                reach = max(reach, item.interval.end)
            }
            return total
        }
        var tracked: TimeInterval { blocks.reduce(0) { $0 + $1.duration } }
        var isToday: Bool { Calendar.current.isDateInToday(day.start) }
    }

    private var columns: [Column] {
        guard let first = days.first, let last = days.last else { return [] }
        let entries = model.calendarEntries(in: DateInterval(start: first, end: CalendarMath.interval(of: last).end))
        return days.map { start in
            let day = CalendarMath.interval(of: start)
            return Column(day: day, placed: Analyzer.place(entries, in: day), allDay: Analyzer.allDay(entries, in: day),
                          blocks: model.calendarBlocks(on: day))
        }
    }

    var body: some View {
        let columns = columns
        Card(padding: EdgeInsets()) {
            VStack(spacing: 0) {
                heads(columns)
                if columns.contains(where: { !$0.allDay.isEmpty }) {
                    Hairline()
                    allDay(columns)
                }
                Hairline()
                ScrollViewReader { proxy in
                    ScrollView {
                        hours(columns)
                            .padding(.vertical, 10)
                    }
                    .onAppear { proxy.scrollTo(firstHour(columns), anchor: .top) }
                    .onChange(of: days) { proxy.scrollTo(firstHour(columns), anchor: .top) }
                }
            }
            .frame(maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// The hour to start at: a little before now, or before the day's first entry.
    private func firstHour(_ columns: [Column]) -> Int {
        let calendar = Calendar.current
        if columns.contains(where: \.isToday) { return max(0, calendar.component(.hour, from: Date()) - 4) }
        let starts = columns.flatMap { $0.placed.map(\.interval.start) + $0.blocks.map(\.start) }
        let earliest = starts.map { calendar.component(.hour, from: $0) }.min() ?? 9
        return max(0, min(earliest - 1, 14))
    }

    // The row above the hours: what each column is.
    private func heads(_ columns: [Column]) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            if single, let column = columns.first {
                head(L("Planned"), column.planned, symbol: "calendar")
                head(L("What happened"), column.tracked, symbol: "waveform.path.ecg")
            } else {
                ForEach(columns) { column in
                    Button { model.showCalendar(day: column.day.start) } label: {
                        HStack(spacing: 6) {
                            Text(Fmt.weekday(column.day.start))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(column.isToday ? Theme.accent : Theme.muted)
                            DayNumber(day: column.day.start, isToday: column.isToday, size: 22)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(Fmt.day(column.day.start))
                    .accessibilityLabel(Fmt.day(column.day.start))
                }
            }
        }
        .frame(height: 40)
    }

    private func head(_ title: String, _ seconds: TimeInterval, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            Text(title).fontWeight(.semibold)
            if seconds >= 60 { Text(Fmt.duration(seconds)).foregroundStyle(Theme.muted) }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func allDay(_ columns: [Column]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(L("All day"))
                .font(.system(size: 10)).foregroundStyle(Theme.muted)
                .frame(width: gutter - 8, alignment: .trailing)
                .padding(.trailing, 8).padding(.top, 3)
            ForEach(columns) { column in
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(column.allDay.prefix(3).enumerated()), id: \.offset) { _, entry in
                        AllDayChip(entry: entry, fills: !single)
                    }
                    if column.allDay.count > 3 {
                        Text(String(format: L("%d more"), column.allDay.count - 3))
                            .font(.system(size: 10)).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.horizontal, single ? 8 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 6)
    }

    private func hours(_ columns: [Column]) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    HStack(alignment: .top, spacing: 0) {
                        Text(String(format: "%02d:00", hour))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                            .frame(width: gutter - 8, alignment: .trailing)
                            .offset(y: -6)
                        Rectangle().fill(Theme.line.opacity(0.7)).frame(height: 1).padding(.leading, 8)
                    }
                    .frame(height: hourHeight, alignment: .top)
                    .id(hour)
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 0) {
                Color.clear.frame(width: gutter)
                ForEach(columns) { column in
                    DayColumn(column: column, single: single, hourHeight: hourHeight)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .leading) { Rectangle().fill(Theme.line.opacity(0.7)).frame(width: 1) }
                }
            }
            .frame(height: hourHeight * 24)
        }
    }
}

private struct AllDayChip: View {
    let entry: CalendarEntry
    let fills: Bool

    var body: some View {
        Text(entry.title.isEmpty ? L("Untitled") : entry.title)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .frame(maxWidth: fills ? .infinity : nil, alignment: .leading)
            .background(eventColor(entry).opacity(0.2), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .help(entry.title + " · " + entry.calendar)
    }
}

/// The number of a day; today's sits in a filled circle, as in Calendar.
private struct DayNumber: View {
    let day: Date
    let isToday: Bool
    var size: CGFloat = 22
    var dimmed = false

    var body: some View {
        Text("\(Calendar.current.component(.day, from: day))")
            .font(.system(size: size * 0.55, weight: isToday ? .bold : .semibold).monospacedDigit())
            .foregroundStyle(isToday ? Theme.onAccent : (dimmed ? Theme.muted.opacity(0.6) : Theme.ink))
            .frame(minWidth: size, minHeight: size)
            .background { if isToday { Circle().fill(Theme.accent) } }
    }
}

/// One day of the hour grid.
private struct DayColumn: View {
    @EnvironmentObject private var model: AppModel
    let column: HourGrid.Column
    let single: Bool
    let hourHeight: CGFloat

    private func y(_ date: Date) -> CGFloat {
        CGFloat(date.timeIntervalSince(column.day.start) / 3600) * hourHeight
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            // One day: the plan on the left half, what happened on the right.
            // A week: events across the column, with what happened as a strip.
            let plan = single ? (x: CGFloat(6), width: width / 2 - 10) : (x: CGFloat(11), width: width - 14)
            ZStack(alignment: .topLeading) {
                if single {
                    Rectangle().fill(Theme.line.opacity(0.7)).frame(width: 1).offset(x: width / 2)
                }
                ForEach(column.placed) { item in
                    let slot = plan.width / CGFloat(item.columns)
                    let height = max(16, y(item.interval.end) - y(item.interval.start) - 1)
                    EventBlock(item: item, width: max(8, slot - 2), height: height)
                        .offset(x: plan.x + slot * CGFloat(item.column), y: y(item.interval.start))
                }
                ForEach(column.blocks) { block in
                    let height = max(3, y(block.end) - y(block.start) - 1)
                    if single {
                        RecordBlock(block: block, width: width / 2 - 12, height: height)
                            .offset(x: width / 2 + 6, y: y(block.start))
                    } else {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Palette.color(block.tag))
                            .frame(width: 5, height: height)
                            .offset(x: 3, y: y(block.start))
                            .help("\(tagName(block.tag)) · \(Fmt.time(block.start)) – \(Fmt.time(block.end))")
                    }
                }
                if column.isToday {
                    HStack(spacing: 0) {
                        Circle().fill(Theme.accent).frame(width: 7, height: 7)
                        Rectangle().fill(Theme.accent).frame(height: 1.5)
                    }
                    .offset(x: -3, y: y(Date()) - 3.5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }
}

/// A calendar event in the hour grid. A click shows what was recorded during it.
private struct EventBlock: View {
    let item: PlacedEntry
    let width: CGFloat
    let height: CGFloat
    @State private var showsDetail = false

    var body: some View {
        let color = eventColor(item.entry)
        let title = item.entry.title.isEmpty ? L("Untitled") : item.entry.title
        Button { showsDetail = true } label: {
            HStack(spacing: 0) {
                Rectangle().fill(color).frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(height >= 58 ? 2 : 1)
                    if height >= 32 {
                        Text("\(Fmt.time(item.interval.start)) – \(Fmt.time(item.interval.end))")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.top, height >= 22 ? 3 : 0)
                .frame(maxHeight: .infinity, alignment: height >= 22 ? .top : .center)
                Spacer(minLength: 0)
            }
            .frame(width: width, height: height, alignment: .leading)
            .background(color.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(title) · \(Fmt.time(item.interval.start)) – \(Fmt.time(item.interval.end))")
        .accessibilityLabel("\(title), \(Fmt.time(item.interval.start)) – \(Fmt.time(item.interval.end)), \(item.entry.calendar)")
        .popover(isPresented: $showsDetail, arrowEdge: .trailing) { EventDetail(item: item) }
    }
}

/// What was recorded while an event ran.
private struct EventDetail: View {
    @EnvironmentObject private var model: AppModel
    let item: PlacedEntry

    var body: some View {
        let ahead = item.interval.start > Date()
        let summary = ahead ? DaySummary() : model.calendarSummary(during: item.interval)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.entry.title.isEmpty ? L("Untitled") : item.entry.title)
                    .font(.system(size: 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(Fmt.day(item.interval.start)) · \(Fmt.time(item.interval.start)) – \(Fmt.time(item.interval.end)) · \(Fmt.duration(item.interval.duration))")
                    .foregroundStyle(Theme.muted)
                HStack(spacing: 5) {
                    Circle().fill(eventColor(item.entry)).frame(width: 7, height: 7)
                    Text(item.entry.calendar).foregroundStyle(Theme.muted)
                }
            }
            Hairline()
            if ahead {
                Text(L("Not yet")).foregroundStyle(Theme.muted)
            } else if summary.total < 60 {
                Text(L("Away from the Mac")).foregroundStyle(Theme.muted)
            } else {
                Text(String(format: L("%@ at the Mac"), Fmt.duration(summary.total))).fontWeight(.semibold)
                Lane(pieces: pieces(summary), height: 8, radius: 3)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(summary.byTag.prefix(4)) { total in
                        HStack(spacing: 6) {
                            Swatch(total.tag, size: 8)
                            Text(tagName(total.tag))
                            Spacer()
                            Text(Fmt.duration(total.seconds)).foregroundStyle(Theme.muted)
                        }
                    }
                }
                Button(L("See in Timeline")) { model.showTimeline(during: item.interval) }.buttonStyle(.trLink)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.ink)
        .padding(14)
        .frame(width: 270, alignment: .leading)
    }

    private func pieces(_ summary: DaySummary) -> [Lane.Piece] {
        var at = 0.0
        return summary.byTag.enumerated().map { index, total in
            let length = total.seconds / item.interval.duration
            defer { at += length }
            return Lane.Piece(id: index, start: at, length: length, color: Palette.color(total.tag),
                              tip: "\(tagName(total.tag)) \(Fmt.duration(total.seconds))")
        }
    }
}

/// A stretch of recorded time in the day view, in its tag's color.
private struct RecordBlock: View {
    @EnvironmentObject private var model: AppModel
    let block: Block
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let text = block.tag == nil ? Theme.ink : Color.white
        Button { model.showTimeline(during: DateInterval(start: block.start, end: block.end)) } label: {
            VStack(alignment: .leading, spacing: 1) {
                if height >= 16 {
                    Text(tagName(block.tag))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                if height >= 32 {
                    Text(block.title)
                        .font(.system(size: 10))
                        .opacity(0.9)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(text)
            .padding(.horizontal, 6)
            .padding(.top, height >= 22 ? 3 : 0)
            .frame(width: max(8, width), height: height, alignment: height >= 22 ? .topLeading : .leading)
            .background(Palette.color(block.tag))
            .clipShape(RoundedRectangle(cornerRadius: min(5, height / 2), style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tagName(block.tag)) · \(Fmt.time(block.start)) – \(Fmt.time(block.end)) · \(Fmt.duration(block.duration)) · \(block.title)")
        .accessibilityLabel("\(tagName(block.tag)), \(Fmt.time(block.start)) – \(Fmt.time(block.end)), \(block.title)")
    }
}

// MARK: Month

/// The month as weeks: each day with its events and its recorded time.
private struct MonthGrid: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let calendar = Calendar.current
        let month = model.calendarInterval
        let first = calendar.dateInterval(of: .weekOfYear, for: month.start)?.start ?? month.start
        let last = calendar.dateInterval(of: .weekOfYear, for: month.end.addingTimeInterval(-1))?.end ?? month.end
        let shown = DateInterval(start: first, end: last)
        let days = CalendarMath.days(in: shown)
        let weeks = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
        let entries = model.calendarEntries(in: shown)
        let totals = model.calendarTotals(in: shown)
        let most = max(totals.values.map(\.total).max() ?? 0, 3600)

        Card(padding: EdgeInsets()) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(CalendarMath.weekdays.enumerated()), id: \.offset) { _, name in
                        Text(name)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 10)
                    }
                }
                .frame(height: 30)
                Hairline()
                GeometryReader { geo in
                    let height = geo.size.height / CGFloat(max(weeks.count, 1))
                    VStack(spacing: 0) {
                        ForEach(weeks, id: \.first) { week in
                            HStack(spacing: 0) {
                                ForEach(week, id: \.self) { day in
                                    let interval = CalendarMath.interval(of: day)
                                    MonthCell(day: day, inMonth: month.contains(day),
                                              entries: entries.filter { $0.end > interval.start && $0.start < interval.end }
                                                  .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) },
                                              total: totals[day], most: most, height: height)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: height)
                                        .overlay(alignment: .trailing) { Rectangle().fill(Theme.line.opacity(0.7)).frame(width: 1) }
                                }
                            }
                            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.7)).frame(height: 1) }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

private struct MonthCell: View {
    @EnvironmentObject private var model: AppModel
    let day: Date
    let inMonth: Bool
    let entries: [CalendarEntry]
    let total: DayTotal?
    let most: TimeInterval
    let height: CGFloat
    @State private var hovered = false

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        let tracked = total?.total ?? 0
        // What is left between the day's number and the bar of recorded time.
        let room = max(0, Int((height - 30 - (tracked >= 60 ? 14 : 4)) / 16))
        let shown = entries.count > room ? max(0, room - 1) : entries.count
        Button { model.showCalendar(day: day) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    DayNumber(day: day, isToday: isToday, size: 20, dimmed: !inMonth)
                    Spacer(minLength: 0)
                    if tracked >= 60 {
                        Text(Fmt.duration(tracked))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                }
                ForEach(Array(entries.prefix(shown).enumerated()), id: \.offset) { _, entry in
                    line(entry)
                }
                if entries.count > shown, room > 0 {
                    Text(String(format: L("%d more"), entries.count - shown))
                        .font(.system(size: 10)).foregroundStyle(Theme.muted)
                        .padding(.leading, 2)
                }
                Spacer(minLength: 0)
                if tracked >= 60, let total {
                    bar(total)
                }
            }
            .padding(EdgeInsets(top: 5, leading: 6, bottom: 6, trailing: 7))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .opacity(inMonth ? 1 : 0.5)
            .background(hovered ? Theme.hover.opacity(0.6) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(label(tracked))
    }

    private func label(_ tracked: TimeInterval) -> String {
        var parts = [Fmt.day(day)]
        if !entries.isEmpty { parts.append(entries.map(\.title).joined(separator: ", ")) }
        if tracked >= 60 { parts.append(String(format: L("%@ at the Mac"), Fmt.duration(tracked))) }
        return parts.joined(separator: ". ")
    }

    @ViewBuilder private func line(_ entry: CalendarEntry) -> some View {
        let title = entry.title.isEmpty ? L("Untitled") : entry.title
        if entry.allDay {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 14, alignment: .leading)
                .background(eventColor(entry).opacity(0.2), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
        } else {
            HStack(spacing: 4) {
                Circle().fill(eventColor(entry)).frame(width: 5, height: 5)
                Text(Fmt.time(max(entry.start, day)))
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.muted)
                Text(title).font(.system(size: 11)).lineLimit(1)
            }
            .frame(height: 14)
        }
    }

    /// Recorded time by tag; its length is the day's share of the busiest day shown.
    private func bar(_ total: DayTotal) -> some View {
        GeometryReader { geo in
            HStack(spacing: 1) {
                ForEach(total.byTag) { tag in
                    Rectangle().fill(Palette.color(tag.tag))
                        .frame(width: max(1, geo.size.width * CGFloat(tag.seconds / most) - 1))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

// MARK: Year

/// Twelve small months: how much was recorded each day, and which days have events.
private struct YearGrid: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.pageWidth) private var pageWidth

    var body: some View {
        let calendar = Calendar.current
        let year = model.calendarInterval
        let months = (0..<12).compactMap { calendar.date(byAdding: .month, value: $0, to: year.start) }
        let totals = model.calendarTotals(in: year)
        let most = max(totals.values.map(\.total).max() ?? 0, 3600)
        let marked = eventDays(in: year)
        let count = pageWidth < 700 ? 2 : (pageWidth < 1000 ? 3 : 4)

        Card(padding: EdgeInsets()) {
            GeometryReader { geo in
            // The months share the height there is, within what still reads well.
            let rows = CGFloat((12 + count - 1) / count)
            let free = geo.size.height - 44 - 32 - (rows - 1) * 24 - rows * 47
            let cell = min(32, max(22, (free / (rows * 6)).rounded(.down)))
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: count),
                              spacing: 24) {
                        ForEach(months, id: \.self) { month in
                            MiniMonth(month: month, totals: totals, most: most, marked: marked, cell: cell)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(L("Less"))
                        ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { level in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(level == 0 ? Theme.fill : Theme.accent.opacity(MiniMonth.opacity(level)))
                                .frame(width: 12, height: 12)
                        }
                        Text(L("More time recorded"))
                        Circle().fill(Theme.ink).frame(width: 4, height: 4).padding(.leading, 12)
                        Text(L("Events in the calendar"))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
                }
                .padding(22)
            }
            }
            .frame(maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// The days of the year that an event touches.
    private func eventDays(in year: DateInterval) -> Set<Date> {
        let calendar = Calendar.current
        var days: Set<Date> = []
        for entry in model.calendarEntries(in: year) {
            var day = calendar.startOfDay(for: max(entry.start, year.start))
            let end = min(entry.end, year.end)
            while day < end {
                days.insert(day)
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? day + 86_400
            }
        }
        return days
    }
}

private struct MiniMonth: View {
    @EnvironmentObject private var model: AppModel
    let month: Date
    let totals: [Date: DayTotal]
    let most: TimeInterval
    let marked: Set<Date>
    var cell: CGFloat = 22

    static func opacity(_ level: Double) -> Double { 0.14 + 0.76 * level }

    var body: some View {
        let calendar = Calendar.current
        let interval = calendar.dateInterval(of: .month, for: month) ?? DateInterval(start: month, duration: 30 * 86_400)
        let days = CalendarMath.days(in: interval)
        let isCurrent = interval.contains(Date())
        let grid = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
        VStack(alignment: .leading, spacing: 6) {
            Button { model.showCalendar(day: month, mode: .month) } label: {
                Text(CalendarMath.monthName(month))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.ink)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            LazyVGrid(columns: grid, spacing: 2) {
                ForEach(Array(CalendarMath.weekdays.enumerated()), id: \.offset) { _, name in
                    Text(String(name.suffix(L10n.isChinese ? 1 : name.count).prefix(L10n.isChinese ? 1 : 2)))
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.muted)
                        .frame(height: 14)
                        .accessibilityHidden(true)
                }
                ForEach(0..<CalendarMath.lead(interval.start), id: \.self) { _ in Color.clear.frame(height: cell - 2) }
                ForEach(days, id: \.self) { day in cell(day) }
            }
        }
    }

    private func cell(_ day: Date) -> some View {
        let tracked = totals[day]?.total ?? 0
        // Raised to a power, so that full days stand apart from half days.
        let level = tracked >= 60 ? pow(min(1, tracked / most), 1.7) : 0
        let isToday = Calendar.current.isDateInToday(day)
        let strong = level > 0.5
        return Button { model.showCalendar(day: day) } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(level > 0 ? Theme.accent.opacity(Self.opacity(level)) : Color.clear)
                Text("\(Calendar.current.component(.day, from: day))")
                    .font(.system(size: 10, weight: isToday ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(strong ? Theme.onAccent : Theme.ink)
                if marked.contains(day) {
                    Circle().fill(strong ? Theme.onAccent : Theme.ink).frame(width: 3, height: 3).offset(y: cell / 2 - 4)
                }
                if isToday {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.ink, lineWidth: 1.5)
                }
            }
            .frame(height: cell - 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tracked >= 60 ? "\(Fmt.day(day)) · \(Fmt.duration(tracked))" : Fmt.day(day))
        .accessibilityLabel(tracked >= 60 ? "\(Fmt.day(day)), \(Fmt.duration(tracked))" : Fmt.day(day))
    }
}
