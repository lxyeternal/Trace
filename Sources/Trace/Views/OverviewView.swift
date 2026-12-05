import SwiftUI
import TraceCore

/// The day at a glance: how much, on what, what is happening now, and where
/// the time went. Everything else is a click away.
struct OverviewView: View {
    @EnvironmentObject private var model: AppModel

    private enum Span: Hashable { case day, week, month }

    var body: some View {
        Page {
            header
            if model.events.isEmpty {
                Card {
                    EmptyState(title: L("No activity recorded"),
                               note: L("Trace records the app, window, file and page you are using. Keep it running and check back in a few minutes."))
                        .frame(minHeight: 420)
                }
            } else {
                DayCard()
                if model.isToday {
                    Fold(below: 820, spacing: 32) {
                        NowShelf(watcher: model.watcher).column(min: 300, max: 400, below: 820)
                        GoalsCard(showsFocusLink: false, raised: false)
                    }
                } else if !model.goals.isEmpty {
                    GoalsCard(showsFocusLink: false, raised: false)
                }
                WhereShelf()
                Fold(below: 820, spacing: 32) {
                    HourlyShelf()
                    FocusShelf().column(min: 320, max: 440, below: 820)
                }
                ActivityShelf()
            }
        }
    }

    private var header: some View {
        PageHeader(title: Fmt.day(model.day), pill: model.isToday ? L("Today") : "") {
            HStack(spacing: 4) {
                IconButton(symbol: "chevron.left", label: L("Previous day")) { model.shiftDay(-1) }
                IconButton(symbol: "chevron.right", label: L("Next day")) { model.shiftDay(1) }
                    .disabled(model.isToday)
                    .opacity(model.isToday ? 0.4 : 1)
            }
        } trailing: {
            if !model.isToday {
                Button(L("Back to today")) { model.goToToday() }.buttonStyle(.trLink)
            }
            Segmented(options: [(Span.day, L("Day")), (.week, L("Week")), (.month, L("Month"))],
                      selection: Binding(get: { Span.day }, set: { span in
                          if span == .week { model.showReport(.week) }
                          if span == .month { model.showReport(.month) }
                      }))
            SearchField(text: $model.query, placeholder: L("Search activity"), width: 150, wantsFocus: $model.wantsSearch)
        }
    }
}

// MARK: The day

/// The total, the day's ribbon and what each tag took.
private struct DayCard: View {
    @EnvironmentObject private var model: AppModel

    private var delta: (text: String, up: Bool)? {
        guard model.yesterdayTotal > 0 else { return nil }
        let diff = model.summary.total - model.yesterdayTotal
        guard abs(diff) >= 60 else { return nil }
        return (String(format: diff > 0 ? L("%@ more than the day before") : L("%@ less than the day before"),
                       Fmt.duration(abs(diff))), diff > 0)
    }

    var body: some View {
        let summary = model.summary
        let scale = DayScale(day: model.day, first: summary.first, last: summary.last)
        let untagged = summary.byTag.first { $0.tag == nil }?.seconds ?? 0
        Card(padding: EdgeInsets(top: 24, leading: 26, bottom: 22, trailing: 26)) {
            VStack(alignment: .leading, spacing: 22) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 24) {
                        total
                        Spacer(minLength: 0)
                        aside(alignment: .trailing)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        total
                        aside(alignment: .leading)
                    }
                }

                DayTrace(scale: scale, blocks: model.blocks, now: model.isToday ? Date() : nil, height: 40) { block in
                    model.showRecords(block: block.start)
                }
                BackgroundLanes(scale: scale)

                FlowLayout(spacing: 22) {
                    ForEach(Array(summary.byTag.prefix(8).enumerated()), id: \.offset) { _, total in
                        share(total, of: summary.total)
                    }
                }

                if untagged >= 15 * 60 {
                    HStack(spacing: 8) {
                        Image(systemName: "tag").foregroundStyle(Theme.muted)
                        Text(String(format: L("%@ has no tag yet."), Fmt.duration(untagged)))
                            .foregroundStyle(Theme.muted)
                        Button(L("Add a rule")) { model.pane = .rules }.buttonStyle(.trLink)
                    }
                    .font(TypeScale.caption)
                }
            }
        }
    }

    private var total: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.isToday ? L("Tracked today") : L("Tracked"))
                .font(TypeScale.caption)
                .foregroundStyle(Theme.muted)
            Text(Fmt.duration(model.summary.total))
                .font(TypeScale.display())
                .tracking(-1)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .combine)
    }

    private func aside(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            if let delta {
                Label(delta.text, systemImage: delta.up ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 13, weight: .medium))
                    .labelStyle(.titleAndIcon)
            }
            if let first = model.summary.first, let last = model.summary.last {
                Text(String(format: L("From %@ to %@"), Fmt.time(first), Fmt.time(last)))
                    .font(TypeScale.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(.bottom, 6)
    }

    private func share(_ total: TagTotal, of all: TimeInterval) -> some View {
        Button { model.showTag(total.id) } label: { shareLabel(total, of: all) }
            .buttonStyle(.plain)
            .help(L("Show this tag in the timeline"))
    }

    private func shareLabel(_ total: TagTotal, of all: TimeInterval) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Swatch(total.tag, size: 9, round: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(tagName(total.tag)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text("\(Fmt.duration(total.seconds)) · \(Int((total.seconds / max(all, 1) * 100).rounded()))%")
                    .font(TypeScale.caption).monospacedDigit()
                    .foregroundStyle(Theme.muted)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

// MARK: Now

/// What is happening at this moment: the app in front, a running session and
/// the next event of the calendar.
private struct NowShelf: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var watcher: ActivityWatcher

    var body: some View {
        Shelf(title: L("Now")) {
            VStack(alignment: .leading, spacing: 10) {
                Well(padding: .hv(16, 14)) { current }
                if model.running != nil {
                    RunningSessionPill()
                } else {
                    Button { model.pane = .focus } label: {
                        Label(L("Start a session"), systemImage: "timer")
                    }
                    .buttonStyle(.trBordered)
                }
                if let next = nextEvent {
                    HStack(spacing: 8) {
                        Circle().fill(next.color.map(Color.init(rgb:)) ?? Theme.muted).frame(width: 7, height: 7)
                        Text(String(format: L("Next: %@ at %@"), next.title, Fmt.time(next.start)))
                            .lineLimit(1)
                    }
                    .font(TypeScale.caption)
                    .foregroundStyle(Theme.muted)
                    .padding(.leading, 4)
                }
            }
        }
    }

    @ViewBuilder private var current: some View {
        if watcher.isPaused {
            HStack(spacing: 10) {
                Image(systemName: "pause.circle.fill").font(.system(size: 24)).foregroundStyle(Theme.muted)
                Text(L("Recording is paused")).font(.system(size: 13, weight: .semibold))
            }
        } else if let sample = watcher.current {
            HStack(spacing: 12) {
                AppIcon(bundleID: sample.bundleID, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sample.appName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !sample.title.isEmpty {
                        Text(sample.title).font(TypeScale.caption).foregroundStyle(Theme.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                if let since = watcher.currentSince {
                    SwiftUI.TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(Fmt.duration(max(60, context.date.timeIntervalSince(since))))
                            .font(TypeScale.caption).monospacedDigit()
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        } else if let last = model.events.last(where: { $0.layer == Layer.front.rawValue }) {
            // Trace itself is in front: show what came before it.
            HStack(spacing: 12) {
                AppIcon(bundleID: last.bundleID, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(last.appName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(last.title.isEmpty ? String(format: L("Last seen at %@"), Fmt.time(last.end))
                                            : last.title)
                        .font(TypeScale.caption).foregroundStyle(Theme.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Text(Fmt.duration(max(60, last.duration)))
                    .font(TypeScale.caption).monospacedDigit()
                    .foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(L("Nothing in front right now")).foregroundStyle(Theme.muted)
        }
    }

    private var nextEvent: CalendarEntry? {
        guard model.showsCalendar else { return nil }
        let now = Date()
        return model.calendarEntries(in: DateInterval(start: now, end: model.dayInterval.end))
            .filter { !$0.allDay && $0.start > now }
            .min { $0.start < $1.start }
    }
}

// MARK: Where the time went

/// The apps, documents, sites and projects of the day, the biggest first.
private struct WhereShelf: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let report = model.report(for: model.dayInterval)
        let items = (report.files.map { ($0, "doc") } + report.sites.map { ($0, "globe") })
            .sorted { $0.0.seconds > $1.0.seconds }
        Shelf(title: L("Where the time went")) {
            Button(L("Open timeline")) { model.timelineMode = .gantt; model.pane = .timeline }
                .buttonStyle(.trLink)
        } content: {
            Fold(below: 760, spacing: 28) {
                column(L("Apps")) {
                    let apps = Array(model.summary.byApp.prefix(5))
                    ForEach(apps) { app in
                        row(app.appName, app.seconds, of: apps.first?.seconds ?? 1, color: Palette.color(app.tag)) {
                            AppIcon(bundleID: app.bundleID, size: 18)
                        }
                    }
                }
                if !items.isEmpty {
                    column(L("Documents and sites")) {
                        ForEach(Array(items.prefix(5).enumerated()), id: \.offset) { _, item in
                            row(item.1 == "doc" ? (item.0.label as NSString).lastPathComponent : item.0.label, item.0.seconds, of: items.first?.0.seconds ?? 1, color: Theme.muted.opacity(0.5)) {
                                Image(systemName: item.1).font(.system(size: 12)).foregroundStyle(Theme.muted)
                                    .frame(width: 18)
                            }
                        }
                    }
                }
                if !report.projects.isEmpty {
                    column(L("Projects")) {
                        ForEach(Array(report.projects.prefix(5))) { project in
                            row(project.label, project.seconds, of: report.projects.first?.seconds ?? 1, color: Theme.muted.opacity(0.5)) {
                                Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(Theme.muted)
                                    .frame(width: 18)
                            }
                        }
                    }
                }
            }
        }
    }

    private func column<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(TypeScale.caption.weight(.medium)).foregroundStyle(Theme.muted)
            rows()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row<Icon: View>(_ label: String, _ seconds: TimeInterval, of top: TimeInterval, color: Color,
                                 @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                icon()
                Text(label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(Fmt.duration(seconds)).monospacedDigit().foregroundStyle(Theme.muted)
            }
            Meter(fraction: seconds / max(top, 1), color: color, height: 4)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Focus

private struct FocusShelf: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let focus = model.focus
        Shelf(title: L("Focus")) {
            Button(L("Open Focus")) { model.pane = .focus }.buttonStyle(.trLink)
        } content: {
            Well(padding: .hv(20, 16)) {
                HStack(alignment: .top, spacing: 16) { stats(focus) }
            }
        }
    }

    @ViewBuilder private func stats(_ focus: FocusSummary) -> some View {
        Stat(title: L("Deep work"), value: Fmt.duration(focus.deepSeconds),
             detail: String(format: L("%d stretches"), focus.deepCount))
        Stat(title: L("Longest stretch"), value: Fmt.duration(focus.longestDeep))
        Stat(title: L("App switches"), value: "\(focus.switches)",
             detail: focus.switchesPerHour > 0 ? String(format: L("%.0f per hour"), focus.switchesPerHour) : "")
        Stat(title: L("Away"), value: Fmt.duration(model.away))
    }
}

// MARK: Sound and calls

/// Thin lanes under the day's ribbon: when sound played and when the
/// microphone was in use. Shown only when there was any.
private struct BackgroundLanes: View {
    @EnvironmentObject private var model: AppModel
    let scale: DayScale

    var body: some View {
        let sound = pieces(.audio), calls = pieces(.mic)
        if !sound.isEmpty || !calls.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !sound.isEmpty { lane(L("Sound"), "speaker.wave.2", sound, L("When sound was playing")) }
                if !calls.isEmpty { lane(L("Calls"), "phone", calls, L("When the microphone was in use")) }
            }
        }
    }

    private func lane(_ title: String, _ symbol: String, _ pieces: [Lane.Piece], _ label: String) -> some View {
        HStack(spacing: 10) {
            Label(title, systemImage: symbol)
                .font(TypeScale.caption).foregroundStyle(Theme.muted)
                .frame(width: 64, alignment: .leading)
            Lane(pieces: pieces, height: 8, radius: 3).accessibilityLabel(label)
        }
    }

    private func pieces(_ layer: Layer) -> [Lane.Piece] {
        model.background.filter { $0.layer == layer.rawValue && $0.duration >= 20 }.enumerated().map { index, event in
            let start = max(event.start, model.dayInterval.start), end = min(event.end, model.dayInterval.end)
            return .init(id: index, start: scale.fraction(start), length: scale.length(end.timeIntervalSince(start)),
                         color: Palette.color(model.tagger.primary(for: event)),
                         tip: "\(event.appName) · \(Fmt.time(start)) – \(Fmt.time(end))", opacity: 0.6)
        }
    }
}

// MARK: By hour

/// One column per hour, filled by tag.
private struct HourlyShelf: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let scale = DayScale(day: model.day, first: model.summary.first, last: model.summary.last)
        let hours = Array(scale.hours.lowerBound..<scale.hours.upperBound)
        let byHour = Dictionary(grouping: model.summary.hourly, by: \.hour)
        Shelf(title: L("By hour"), note: L("60 minutes per column, stacked by tag")) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(hours, id: \.self) { hour in
                    let slices = byHour[hour] ?? []
                    let spent = slices.reduce(0) { $0 + $1.seconds }
                    // Two Macs in use at once can add up to more than an hour.
                    let full = max(3600, spent)
                    VStack(spacing: 6) {
                        PillColumn(segments: slices.map { (fraction: $0.seconds / full, color: Palette.color($0.tag)) })
                        Text(String(format: "%02d", hour)).font(TypeScale.micro).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(String(format: "%02d:00", hour)) · \(Fmt.duration(spent))")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(format: "%02d:00", hour))
                    .accessibilityValue(Accessible.breakdown(slices.map { ($0.tag, $0.seconds) }))
                }
            }
            .frame(height: 150)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Tracked time per hour, stacked by tag"))
        }
    }
}

// MARK: Activity log

/// The latest records of the day; search narrows them.
private struct ActivityShelf: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let rows = Array(model.events.filter { $0.duration >= 5 && model.passesFilter($0) }.suffix(8).reversed())
        Shelf(title: L("Activity log")) {
            Button(L("View all")) { model.showRecords() }.buttonStyle(.trLink)
        } content: {
            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text(L("No matching records")).foregroundStyle(Theme.muted).padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, event in
                    if index > 0 { Hairline().padding(.leading, 16) }
                    Button { model.showRecords(event: event.id) } label: { ActivityRow(event: event) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .raised(radius: 12)
        }
    }
}

private struct ActivityRow: View {
    @EnvironmentObject private var model: AppModel
    let event: ActivityEvent
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Text(Fmt.time(event.start)).monospacedDigit().foregroundStyle(Theme.muted).frame(width: 44, alignment: .leading)
            AppIcon(bundleID: event.bundleID, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.headline).fontWeight(.medium).lineLimit(1)
                if let detail = event.detail {
                    Text(detail).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            TagChip(tag: model.tagger.primary(for: event))
            Text(Fmt.duration(event.duration)).monospacedDigit().foregroundStyle(Theme.muted)
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(hovering ? Theme.hover : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
