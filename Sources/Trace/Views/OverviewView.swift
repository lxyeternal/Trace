import SwiftUI
import TraceCore

struct OverviewView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""

    var body: some View {
        Page(scrollKey: search) {
            PageHeader(title: L("Overview")) {
                DayNavigator()
                Menu {
                    ForEach(ReportPeriod.allCases) { period in
                        Button(period.title) { model.showReport(period) }
                    }
                } label: {
                    Label(L("Reports"), systemImage: "chart.bar")
                }
                .fixedSize()
                .menuStyle(.borderlessButton)
                .foregroundStyle(Theme.accent)
                .help(L("Reports"))
                SearchField(text: $search, placeholder: L("Search activity"), width: 158, wantsFocus: $model.wantsSearch)
            }
        } content: {
            if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ActivityShelf(search: search)
            } else if model.summary.total == 0 {
                Card {
                    EmptyState(title: L("No activity recorded"),
                               note: model.isToday
                               ? L("Trace records the app, window, file and page you are using. Keep it running and check back in a few minutes.")
                               : L("Pick another period with the arrows above."))
                        .frame(minHeight: 300)
                }
                if model.isToday { NowShelf(watcher: model.watcher) }
            } else {
                DayCard()
                DayRibbon()
                Fold(below: 860, spacing: 20) {
                    WhereShelf()
                    VStack(spacing: 20) {
                        if model.isToday { NowShelf(watcher: model.watcher) }
                        GoalsCard()
                    }
                    .column(min: 320, max: 380)
                }
                FocusShelf()
                ActivityShelf()
            }
        }
    }
}

private struct DayCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var highlighted: Int64?

    var body: some View {
        let summary = model.summary
        Card(padding: .hv(24, 20)) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 24) {
                    total
                        .frame(minWidth: 210, maxWidth: 262, alignment: .leading)
                    HourlyChart(highlightedTag: highlighted)
                }
                Hairline()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 154), spacing: 12)], alignment: .leading, spacing: 6) {
                    ForEach(summary.byTag) { value in
                        share(value, of: summary.total)
                    }
                }
                if let untagged = summary.byTag.first(where: { $0.tag == nil }), untagged.seconds >= 900 {
                    HStack(spacing: 8) {
                        Image(systemName: "tag")
                        Text(String(format: L("%@ has no tag yet."), Fmt.duration(untagged.seconds)))
                        Button(L("Add a rule")) { model.pane = .rules }.buttonStyle(.trLink)
                    }
                    .foregroundStyle(Theme.muted)
                    .font(TypeScale.caption)
                }
            }
        }
    }

    private var total: some View {
        let diff = model.summary.total - model.yesterdayTotal
        return VStack(alignment: .leading, spacing: 9) {
            Label(model.isToday ? L("Tracked today") : L("Tracked"), systemImage: "clock")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.muted)
            Text(Fmt.duration(model.summary.total))
                .font(TypeScale.display(44))
                .tracking(-1.2)
                .lineLimit(1)
                .minimumScaleFactor(0.58)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.summary.total)
            if model.yesterdayTotal > 0, abs(diff) >= 60 {
                Label(String(format: diff > 0 ? L("%@ more than the day before") : L("%@ less than the day before"),
                             Fmt.duration(abs(diff))), systemImage: diff > 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 13, weight: .medium))
            }
            if let first = model.summary.first, let last = model.summary.last {
                Text(String(format: L("From %@ to %@"), Fmt.time(first), Fmt.time(last)))
                    .font(TypeScale.caption).foregroundStyle(Theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func share(_ total: TagTotal, of all: TimeInterval) -> some View {
        Button { model.showTag(total.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                Swatch(total.tag, size: 10, round: true).padding(.top, 3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tagName(total.tag)).fontWeight(.semibold).lineLimit(1)
                    Text("\(Fmt.duration(total.seconds)) · \(Int((total.seconds / max(all, 1) * 100).rounded()))%")
                        .font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                Spacer(minLength: 0)
            }
            .padding(.hv(6, 5))
        }
        .buttonStyle(RowFeedback())
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                if inside { highlighted = total.id } else if highlighted == total.id { highlighted = nil }
            }
        }
        .help(L("Show this tag in the timeline"))
    }
}

private struct DayRibbon: View {
    @EnvironmentObject private var model: AppModel
    @State private var hovered: Block?

    var body: some View {
        let scale = DayScale(day: model.day, first: model.summary.first, last: model.summary.last)
        Card(padding: .hv(22, 16)) {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Text(L("Timeline")).font(TypeScale.heading)
                    if let hovered {
                        Swatch(hovered.tag, size: 8, round: true)
                        Text("\(Fmt.time(hovered.start)) – \(Fmt.time(hovered.end))")
                        Text(hovered.title).lineLimit(1).truncationMode(.middle).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                    Button(L("Open timeline")) { model.openDayTimeline(.gantt) }
                        .buttonStyle(.trLink).fixedSize()
                }
                HStack(alignment: .top, spacing: 10) {
                    if model.background.contains(where: { ($0.layer == Layer.audio.rawValue || $0.layer == Layer.mic.rawValue) && $0.duration >= 20 }) {
                        Label(L("Tags"), systemImage: "tag")
                            .font(TypeScale.caption).foregroundStyle(Theme.muted)
                            .frame(width: 78, height: 26, alignment: .leading)
                    }
                    DayTrace(scale: scale, blocks: model.blocks, now: model.isToday ? Date() : nil,
                             height: 26, onInspect: { hovered = $0 }) { block in
                        model.showRecords(block: block.start)
                    }
                }
                BackgroundLanes(scale: scale)
            }
        }
    }
}

// MARK: Now

/// What is happening at this moment: the app in front, a running session and
/// the next event of the calendar.
private struct NowShelf: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var watcher: ActivityWatcher

    @State private var picking = false

    var body: some View {
        Card(padding: .hv(18, 16)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("Now")).font(TypeScale.heading)
                    Spacer()
                    if model.running == nil {
                        Button { picking = true } label: {
                            Label(L("Start a session"), systemImage: "play.fill")
                        }
                        .buttonStyle(.trBordered)
                        .popover(isPresented: $picking) {
                            SessionCard().environmentObject(model).frame(width: 420)
                        }
                    }
                }
                current
                    .onChange(of: model.running?.id) { _, id in if id != nil { picking = false } }
                if model.running != nil { RunningSessionPill() }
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

private struct WhereShelf: View {
    @EnvironmentObject private var model: AppModel
    @State private var category = Category.apps
    private enum Category { case apps, documents, projects }

    var body: some View {
        let report = model.dayReport
        let documents = (report.files.map { ($0, "doc") } + report.sites.map { ($0, "globe") })
            .sorted { $0.0.seconds > $1.0.seconds }
        Card(padding: .hv(18, 16)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("Where the time went")).font(TypeScale.heading)
                    Spacer()
                    Button(L("View all")) {
                        model.openDayTimeline(category == .projects ? .byProject : .byApp)
                    }.buttonStyle(.trLink)
                }
                Picker(L("Where the time went"), selection: $category) {
                    Text(L("Apps")).tag(Category.apps)
                    Text(L("Documents and sites")).tag(Category.documents)
                    Text(L("Projects")).tag(Category.projects)
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.large)
                VStack(spacing: 2) {
                    switch category {
                    case .apps:
                        let apps = model.summary.byApp
                        ForEach(apps.prefix(6)) { app in
                            row(app.appName, app.seconds, top: apps.first?.seconds, color: Palette.color(app.tag),
                                filter: .app(app.bundleID, app.appName)) {
                                AppIcon(bundleID: app.bundleID, size: 28)
                            }
                        }
                    case .documents:
                        if documents.isEmpty { empty }
                        ForEach(Array(documents.prefix(6).enumerated()), id: \.offset) { _, item in
                            let name = item.0.label
                            let file = item.1 == "doc"
                            row(file ? (name as NSString).lastPathComponent : name, item.0.seconds,
                                top: documents.first?.0.seconds, filter: file ? .file(name) : .site(name)) {
                                Image(systemName: item.1)
                            }
                        }
                    case .projects:
                        if report.projects.isEmpty { empty }
                        ForEach(report.projects.prefix(6)) { project in
                            row(project.label, project.seconds, top: report.projects.first?.seconds,
                                filter: .project(project.id, project.label)) {
                                Image(systemName: "folder.fill")
                            }
                        }
                    }
                }
                .frame(minHeight: 274, alignment: .top)
            }
        }
    }

    private var empty: some View {
        EmptyState(title: L("No matching records"),
                   note: category == .projects ? L("No files were open in this period, so there are no projects to show.")
                                              : L("Pick another period with the arrows above."),
                   symbol: category == .projects ? "folder" : "doc")
    }

    private func row<Icon: View>(_ label: String, _ seconds: TimeInterval, top: TimeInterval?,
                                 color: Color = Theme.accent, filter: ActivityFilter,
                                 @ViewBuilder icon: () -> Icon) -> some View {
        Button { model.showRecords(filter: filter) } label: {
            HStack(spacing: 12) {
                icon().font(.system(size: 19)).foregroundStyle(Theme.accent).frame(width: 28)
                VStack(spacing: 6) {
                    HStack {
                        Text(label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Fmt.duration(seconds)).foregroundStyle(Theme.muted)
                    }
                    Meter(fraction: seconds / max(top ?? 1, 1), color: color, height: 4)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .frame(height: 44).padding(.horizontal, 6)
        }
        .buttonStyle(RowFeedback())
        .help(filter.title)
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
                .frame(width: 78, alignment: .leading)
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

// MARK: Activity log

/// The latest records of the day; search narrows them.
private struct ActivityShelf: View {
    @EnvironmentObject private var model: AppModel

    var search = ""

    var body: some View {
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let searching = !needle.isEmpty
        let rows = searching ? Array(model.events.filter { $0.matchesSearch(needle) }.reversed())
                             : Array(model.events.filter { $0.duration >= 5 }.suffix(8).reversed())
        Shelf(title: searching ? Fmt.records(rows.count) : L("Activity log")) {
            Button(searching ? L("Open timeline") : L("View all")) { model.showRecords(search: needle) }
                .buttonStyle(.trLink)
                .disabled(rows.isEmpty)
        } content: {
            LazyVStack(spacing: 0) {
                if rows.isEmpty {
                    Text(L("No matching records")).foregroundStyle(Theme.muted).padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, event in
                    if index > 0 { Hairline().padding(.leading, 16) }
                    Button { model.showRecords(event: event.id, search: needle) } label: { ActivityRow(event: event) }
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
