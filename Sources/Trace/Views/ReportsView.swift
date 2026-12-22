import SwiftUI
import TraceCore

extension ReportPeriod {
    var title: String {
        switch self {
        case .week: return L("Week")
        case .month: return L("Month")
        case .year: return L("Year")
        }
    }
}

/// A week, a month or a year at a glance: the trend, where the time went,
/// when in the day it falls, and the sites and files used most.
struct ReportsView: View {
    @EnvironmentObject private var model: AppModel
    /// What is on the page; nil until the first report is ready.
    @State private var shown: LoadedReport?

    private var period: ReportPeriod { model.reportPeriod }

    private var range: DateInterval {
        Calendar.current.dateInterval(of: period.component, for: model.reportAnchor)
            ?? DateInterval(start: model.reportAnchor, duration: 7 * 86_400)
    }

    private var isCurrent: Bool { range.contains(Date()) }

    private var rangeTitle: String {
        switch period {
        case .week: return "\(Fmt.monthDay(range.start)) – \(Fmt.monthDay(range.end.addingTimeInterval(-1)))"
        case .month: return Fmt.month(range.start)
        case .year: return Fmt.year(range.start)
        }
    }

    private var reloadKey: String {
        "\(range.start.timeIntervalSince1970)-\(period.rawValue)-\(model.revision)-\(model.deviceFilter ?? "*")-\(model.lastSync?.timeIntervalSince1970 ?? 0)"
    }

    var body: some View {
        Page(scrollKey: range) {
            PageHeader(title: rangeTitle) {
                PeriodSteps(isCurrent: isCurrent, canGoForward: !isCurrent, backLabel: L("Previous period"), forwardLabel: L("Next period"),
                            back: { shift(-1) }, today: { model.reportAnchor = Date() }, forward: { shift(1) })
            } trailing: {
                Segmented(options: ReportPeriod.allCases.map { ($0, $0.title) }, selection: $model.reportPeriod)
                Button(L("Export CSV")) { model.exportCSV(range, name: rangeTitle) }
                    .buttonStyle(.trBordered)
                    .disabled(shown?.range != range || shown?.report.total == 0)
            }
        } content: {
            if let shown {
                Group { sections(shown) }
                    // The old report stays, dimmed, until the new one is ready.
                    .opacity(shown.range == range ? 1 : 0.45)
                    .allowsHitTesting(shown.range == range)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 420)
            }
        }
        .task(id: reloadKey) {
            let loaded = await LoadedReport.load(period, range, model)
            if !Task.isCancelled { shown = loaded }
        }
    }

    @ViewBuilder private func sections(_ shown: LoadedReport) -> some View {
        if shown.report.total == 0 {
            Card { EmptyState(title: L("Nothing recorded in this period"),
                              note: L("Pick another period with the arrows above."), symbol: "chart.bar")
                .frame(minHeight: 420)
            }
        } else {
            if let review = shown.review {
                ReviewCard(review: review, period: shown.period, isCurrent: shown.range.contains(Date()))
            }
            Fold {
                // The review above already compares the totals.
                TrendCard(report: shown.report, period: shown.period, previousTotal: shown.review == nil ? shown.previousTotal : 0, isCurrent: shown.range.contains(Date()))
                TagSummaryCard(report: shown.report).column(min: 300, max: 380)
            }
            .fixedSize(horizontal: false, vertical: true)
            if shown.period == .year {
                YearCalendarCard(report: shown.report)
            }
            HeatCard(report: shown.report)
            if !shown.report.projects.isEmpty {
                ProjectsCard(report: shown.report)
            }
            Fold(below: 700) {
                if shown.report.byDevice.count > 1 {
                    DeviceCard(report: shown.report)
                }
                ListCard(title: L("Top sites"), rows: Array(shown.report.sites.prefix(6)), mono: false,
                         empty: L("No web pages recorded"))
                ListCard(title: L("Top files"), rows: shown.report.files.prefix(6).map {
                    ItemTotal(label: Analyzer.abbreviate($0.label), seconds: $0.seconds)
                }, mono: true, empty: L("No files recorded"))
            }
        }
    }

    private func shift(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: period.component, value: delta, to: range.start),
              next <= Date() else { return }
        model.reportAnchor = next
    }
}

/// A report with what it is compared with.
struct LoadedReport {
    let period: ReportPeriod
    let range: DateInterval
    var report = RangeReport()
    var previousTotal: TimeInterval = 0
    var review: PeriodReview?

    /// A year is a hundred thousand records, so this happens away from the main thread.
    @MainActor static func load(_ period: ReportPeriod, _ range: DateInterval, _ model: AppModel) async -> LoadedReport {
        let read = model.reader, tagger = model.tagger, projects = model.projects
        // A period still running is compared with the same stretch of the one before.
        let previous = Calendar.current.date(byAdding: period.component, value: -1, to: range.start)
            .flatMap { Calendar.current.dateInterval(of: period.component, for: $0) }
            .map { model.comparable($0, with: range) }
        return await Task.detached(priority: .userInitiated) {
            var loaded = LoadedReport(period: period, range: range)
            let events = read(range)
            loaded.report = Analyzer.report(events, in: range, tagger: tagger, projects: projects)
            guard let previous else { return loaded }
            let before = read(previous)
            loaded.previousTotal = before.reduce(0) { $0 + Analyzer.clipped($1, to: previous) }
            // A year of day-by-day focus is slow and reads poorly; review weeks and months.
            if period != .year, loaded.report.total > 0 {
                loaded.review = Analyzer.review(events, in: range, previous: before, in: previous, tagger: tagger, projects: projects)
            }
            return loaded
        }.value
    }
}

/// One capsule per day (or per month for a year), filled by tag.
private struct TrendCard: View {
    @EnvironmentObject private var model: AppModel
    let report: RangeReport
    let period: ReportPeriod
    let previousTotal: TimeInterval
    /// The period is not over yet.
    let isCurrent: Bool

    private struct Column: Identifiable {
        let id: Int
        let date: Date?
        let label: String
        /// The day or month in full, read out by VoiceOver.
        let name: String
        let total: TimeInterval
        let byTag: [(tag: Tag?, seconds: TimeInterval)]
        let isNow: Bool
    }

    private var columns: [Column] {
        let calendar = Calendar.current
        if period == .year {
            let symbols = Fmt.shortMonths
            return (1...12).map { month in
                let days = report.days.filter { calendar.component(.month, from: $0.day) == month }
                var tags: [Int64: (Tag?, TimeInterval)] = [:]
                for day in days {
                    for t in day.byTag { tags[t.id] = (t.tag, (tags[t.id]?.1 ?? 0) + t.seconds) }
                }
                return Column(id: month, date: days.first?.day, label: symbols[month - 1], name: symbols[month - 1],
                              total: days.reduce(0) { $0 + $1.total },
                              byTag: tags.values.map { ($0.0, $0.1) },
                              isNow: days.contains { calendar.isDateInToday($0.day) })
            }
        }
        return report.days.enumerated().map { index, day in
            let number = calendar.component(.day, from: day.day)
            let label = period == .week ? Fmt.weekday(day.day) : (number == 1 || number % 5 == 0 ? "\(number)" : "")
            return Column(id: index, date: day.day, label: label, name: Fmt.day(day.day), total: day.total,
                          byTag: day.byTag.map { ($0.tag, $0.seconds) }, isNow: calendar.isDateInToday(day.day))
        }
    }

    private var title: String {
        switch period {
        case .week: return L("Daily time this week")
        case .month: return L("Daily time this month")
        case .year: return L("Monthly time this year")
        }
    }

    private var note: String {
        var parts = [L("Daily average") + " " + Fmt.duration(report.dailyAverage)]
        if previousTotal > 0 {
            let percent = Int(((report.total - previousTotal) / previousTotal * 100).rounded())
            parts.append(String(format: isCurrent ? L("%@ vs the same days before") : L("%@ vs previous period"), percent >= 0 ? "+\(percent)%" : "\(percent)%"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let columns = columns
        let peak = max(columns.map(\.total).max() ?? 1, 1)
        // Round the scale up so the tallest column is not flush with the top.
        let ceiling = peak * 1.08
        let width: CGFloat = period == .month ? 12 : 28
        Card(padding: .hv(20, 18)) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(Fmt.duration(report.total)).font(.system(size: 26, weight: .bold)).tracking(-0.5)
                    Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(columns) { column in
                        Button {
                            guard let date = column.date else { return }
                            if period == .year {
                                model.reportAnchor = date
                                model.reportPeriod = .month
                            } else {
                                model.day = date
                                model.openDay()
                            }
                        } label: {
                            VStack(spacing: 6) {
                                Text(period == .month || column.total == 0 ? " "
                                     : (period == .year ? Fmt.hours(column.total) : Fmt.duration(column.total)))
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                PillColumn(segments: column.byTag
                                    .sorted { ($0.tag?.sortOrder ?? .max) < ($1.tag?.sortOrder ?? .max) }
                                    .map { (fraction: $0.seconds / ceiling, color: Palette.color($0.tag)) },
                                    width: width, height: 200)
                                Text(column.label.isEmpty ? " " : column.label)
                                    .font(.system(size: 12, weight: column.isNow ? .bold : .regular))
                                    .foregroundStyle(column.isNow ? Theme.live : Theme.muted)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RowFeedback())
                        .disabled(column.date == nil || column.total <= 0)
                        .help("\(column.name) · \(Fmt.duration(column.total))")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(column.name)
                        .accessibilityValue(Accessible.breakdown(column.byTag))
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(title)
            }
        }
    }
}

private struct TagSummaryCard: View {
    let report: RangeReport

    var body: some View {
        let top = report.byTag.first?.seconds ?? 1
        Card(padding: .hv(20, 18)) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: L("By tag"))
                ForEach(report.byTag.prefix(8)) { total in
                    VStack(spacing: 5) {
                        HStack(spacing: 8) {
                            Swatch(total.tag, size: 9)
                            Text(tagName(total.tag)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(Fmt.duration(total.seconds)).foregroundStyle(Theme.muted)
                            Text("\(Int((total.seconds / max(report.total, 1) * 100).rounded()))%")
                                .fontWeight(.semibold)
                                .frame(width: 36, alignment: .trailing)
                        }
                        Meter(fraction: total.seconds / top, color: Palette.color(total.tag))
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// Hour of day against day of week; darker means more time.
private struct HeatCard: View {
    let report: RangeReport

    var body: some View {
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        let symbols = calendar.shortWeekdaySymbols
        let weekdays = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        let cells = Dictionary(uniqueKeysWithValues: report.heat.map { ($0.id, $0.seconds) })
        let peak = max(report.heat.map(\.seconds).max() ?? 0, 1)

        return Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: L("Active hours"), note: L("The darker the cell, the fuller that hour was"))
                VStack(spacing: 4) {
                    ForEach(weekdays, id: \.self) { weekday in
                        HStack(spacing: 8) {
                            Text(symbols[weekday - 1])
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .frame(width: 32, alignment: .leading)
                            CellCanvas(cells: Array(0..<24)) { hour, size in
                                let width = (size.width - 23 * 3) / 24
                                return CGRect(x: CGFloat(hour) * (width + 3), y: 0, width: width, height: size.height)
                            } draw: { context, hour, rect in
                                let seconds = cells[weekday * 24 + hour] ?? 0
                                context.fill(Path(roundedRect: rect, cornerRadius: 4, style: .continuous),
                                             with: .color(seconds > 0 ? Theme.brand.opacity(0.2 + 0.8 * seconds / peak) : Theme.bg))
                            } tip: { hour in
                                "\(symbols[weekday - 1]) \(String(format: "%02d:00", hour)) · \(Fmt.duration(cells[weekday * 24 + hour] ?? 0))"
                            } isSpoken: { hour in
                                // Empty hours would only be noise to step through.
                                (cells[weekday * 24 + hour] ?? 0) >= 1
                            }
                            .frame(height: 20)
                        }
                    }
                    HStack(spacing: 8) {
                        Color.clear.frame(width: 32, height: 1)
                        HStack {
                            ForEach(["00", "06", "12", "18", "24"], id: \.self) { label in
                                Text(label)
                                if label != "24" { Spacer() }
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("Active hours"))
            }
        }
    }
}

/// A few sentences on what stands out in the period.
private struct ReviewCard: View {
    @EnvironmentObject private var model: AppModel
    let review: PeriodReview
    let period: ReportPeriod

    /// The period is not over yet, so it is compared with as many days.
    let isCurrent: Bool

    private var before: String {
        if isCurrent { return period == .week ? L("the same days last week") : L("the same days last month") }
        return period == .week ? L("the week before") : L("the month before")
    }

    private struct Line: Identifiable {
        let id: Int
        let symbol: String
        let text: String
    }

    private var lines: [Line] {
        var texts: [(String, String)] = []
        if review.previousTotal > 0 {
            let diff = review.total - review.previousTotal
            let percent = Int((abs(diff) / review.previousTotal * 100).rounded())
            texts.append(("clock", String(format: diff >= 0 ? L("%1$@ tracked, %2$@ more than %3$@ (+%4$d%%).")
                                                              : L("%1$@ tracked, %2$@ less than %3$@ (−%4$d%%)."),
                                           Fmt.duration(review.total), Fmt.duration(abs(diff)), before, percent)))
        } else {
            texts.append(("clock", String(format: L("%@ tracked."), Fmt.duration(review.total))))
        }
        if let top = review.topTag, review.total > 0 {
            texts.append(("tag", String(format: L("Most of it went to %1$@: %2$@, %3$d%% of the total."), tagName(top.tag),
                                         Fmt.duration(top.seconds), Int((top.seconds / review.total * 100).rounded()))))
        }
        if let up = review.risers.first {
            var text = String(format: L("%1$@ grew by %2$@"), tagName(up.tag), Fmt.duration(up.delta))
            if let down = review.fallers.first {
                text += L("; ") + String(format: L("%1$@ shrank by %2$@"), tagName(down.tag), Fmt.duration(-down.delta))
            }
            texts.append(("arrow.up.arrow.down", text + L(".")))
        } else if let down = review.fallers.first {
            texts.append(("arrow.up.arrow.down",
                          String(format: L("%1$@ shrank by %2$@"), tagName(down.tag), Fmt.duration(-down.delta)) + L(".")))
        }
        if review.deepSeconds > 0 {
            var text = String(format: L("%@ of deep work"), Fmt.duration(review.deepSeconds))
            if review.previousDeepSeconds > 0 {
                text += String(format: L(" (%1$@ %2$@)"), before, Fmt.duration(review.previousDeepSeconds))
            }
            if let best = review.bestFocusDay {
                text += L("; ") + String(format: L("the most focused day was %1$@ with %2$@"), Fmt.day(best.day), Fmt.duration(best.seconds))
            }
            texts.append(("scope", text + L(".")))
        }
        if let busiest = review.busiest {
            var text = String(format: L("The busiest day was %1$@ with %2$@"), Fmt.day(busiest.day), Fmt.duration(busiest.total))
            if review.switchesPerHour >= 1 {
                text += L("; ") + String(format: L("you switched apps about %d times an hour"), Int(review.switchesPerHour.rounded()))
            }
            texts.append(("calendar", text + L(".")))
        }
        if let project = review.topProject {
            texts.append(("folder", String(format: L("The project you spent the most time in was %1$@: %2$@."),
                                           project.label, Fmt.duration(project.seconds))))
        }
        let fresh = Array(review.newApps.prefix(4)) + Array(review.newSites.prefix(4))
        if !fresh.isEmpty {
            texts.append(("sparkles", String(format: L("New this time: %@."), fresh.joined(separator: L(", ")))))
        }
        return texts.enumerated().map { Line(id: $0.offset, symbol: $0.element.0, text: $0.element.1) }
    }

    var body: some View {
        Card(padding: .hv(20, 16)) {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: period == .week ? L("This week in review") : L("This month in review"))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 24, alignment: .topLeading),
                                    GridItem(.flexible(), spacing: 24, alignment: .topLeading)],
                          alignment: .leading, spacing: 8) {
                    ForEach(lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: line.symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                                .frame(width: 16)
                            Text(line.text).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }
}

/// Time per project, found from the folders of the files that were open.
private struct ProjectsCard: View {
    @EnvironmentObject private var model: AppModel
    let report: RangeReport

    var body: some View {
        let rows = Array(report.projects.prefix(8))
        let top = rows.first?.seconds ?? 1
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionTitle(title: L("Projects"), note: L("Found from the folder each file is in"))
                    Spacer()
                    Button(L("Manage projects")) { model.tagSection = .projects; model.pane = .tags }.buttonStyle(.trLink)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible(), spacing: 28)], spacing: 10) {
                    ForEach(rows) { row in
                        VStack(spacing: 5) {
                            HStack(spacing: 8) {
                                Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(Theme.muted)
                                Text(row.label).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(Fmt.duration(row.seconds)).foregroundStyle(Theme.muted)
                            }
                            Meter(fraction: row.seconds / top, color: Theme.muted.opacity(0.5))
                        }
                    }
                }
            }
        }
    }
}

/// The whole year, one square per day; click a day to open it.
private struct YearCalendarCard: View {
    @EnvironmentObject private var model: AppModel
    let report: RangeReport

    var body: some View {
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        let days = report.days
        let peak = max(days.map(\.total).max() ?? 0, 1)
        // Columns are weeks; pad the first one so that weekdays line up.
        let lead = days.first.map { (calendar.component(.weekday, from: $0.day) - calendar.firstWeekday + 7) % 7 } ?? 0
        let weeks = CGFloat(max(1, (lead + days.count + 6) / 7))
        let side = { (width: CGFloat) in max(2, (width - (weeks - 1) * 3) / weeks) }
        let months = Fmt.shortMonths
        let today = calendar.startOfDay(for: Date())

        return Card(padding: .hv(20, 18)) {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: L("Every day of the year"), note: L("Click a day to open it"))
                HeightForWidth(height: { 15 + side($0) * 7 + 18 }) {
                    CellCanvas(cells: Array(days.indices)) { index, size in
                        let side = side(size.width), slot = lead + index
                        return CGRect(x: CGFloat(slot / 7) * (side + 3), y: 15 + CGFloat(slot % 7) * (side + 3), width: side, height: side)
                    } draw: { context, index, rect in
                        let day = days[index], shape = Path(roundedRect: rect, cornerRadius: 3, style: .continuous)
                        var context = context
                        // The month name sits above the week in which the month starts.
                        if calendar.component(.day, from: day.day) == 1 {
                            context.draw(Text(months[calendar.component(.month, from: day.day) - 1]).font(.system(size: 10)).foregroundStyle(Theme.muted),
                                         at: CGPoint(x: rect.minX, y: 6), anchor: .leading)
                        }
                        if day.day > today { context.opacity = 0.4 }
                        context.fill(shape, with: .color(day.total > 0 ? Theme.brand.opacity(0.22 + 0.78 * day.total / peak) : Theme.bg))
                        if day.day == today {
                            context.stroke(Path(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 2.5, style: .continuous),
                                           with: .color(Theme.ink), lineWidth: 1.5)
                        }
                    } tip: { index in
                        "\(Fmt.day(days[index].day)) · \(Fmt.duration(days[index].total))"
                    } isSpoken: { days[$0].day <= today } action: { index in
                        guard days[index].day <= today else { return }
                        model.day = days[index].day
                        model.openDay()
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("Every day of the year"))
            }
        }
    }
}

/// How the period's time splits between Macs.
private struct DeviceCard: View {
    @EnvironmentObject private var model: AppModel
    let report: RangeReport

    var body: some View {
        let top = report.byDevice.first?.seconds ?? 1
        Group {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: L("By Mac"))
                ForEach(report.byDevice) { item in
                    VStack(spacing: 5) {
                        HStack(spacing: 8) {
                            Image(systemName: "laptopcomputer").font(.system(size: 11)).foregroundStyle(Theme.muted)
                            Text(model.deviceName(forDevice: item.label)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(Fmt.duration(item.seconds)).foregroundStyle(Theme.muted)
                            Text("\(Int((item.seconds / max(report.total, 1) * 100).rounded()))%")
                                .fontWeight(.semibold)
                                .frame(width: 36, alignment: .trailing)
                        }
                        Meter(fraction: item.seconds / top, color: Theme.muted.opacity(0.5))
                    }
                }
            }
        }
    }
}

private struct ListCard: View {
    let title: String
    let rows: [ItemTotal]
    let mono: Bool
    let empty: String

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(title: title).padding(.bottom, 8)
                if rows.isEmpty {
                    Hairline()
                    Text(empty).foregroundStyle(Theme.muted).padding(.vertical, 8)
                }
                ForEach(rows) { row in
                    Hairline()
                    HStack(spacing: 12) {
                        Text(row.label).font(mono ? Theme.mono : .system(size: 13)).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 8)
                        Text(Fmt.duration(row.seconds)).foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }
}
