import SwiftUI
import TraceCore

extension DayMode {
    var title: String {
        switch self {
        case .summary: return L("Summary")
        case .timeline: return L("Top to bottom")
        case .lanes: return L("Lanes")
        case .records: return L("Records")
        }
    }
}

extension DayGrouping {
    var title: String {
        switch self {
        case .tag: return L("By tag")
        case .app: return L("By app")
        case .document: return L("Documents and sites")
        case .project: return L("By project")
        }
    }

    var tree: TreeMode {
        switch self {
        case .tag: return .byTag
        case .app: return .byApp
        case .document: return .byDocument
        case .project: return .byProject
        }
    }
}

/// One day: the ribbon on top, and under it what happened, in as much detail
/// as wanted. A stretch picked on the ribbon narrows everything below it.
struct DayView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Page {
            DayHeader {
                Menu {
                    ForEach(ReportPeriod.allCases) { period in Button(period.title) { model.showReport(period) } }
                } label: { Label(L("Reports"), systemImage: "chart.bar") }
                .menuStyle(.button)
                .buttonStyle(.trBordered)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("Reports"))
                SearchField(text: $model.query, placeholder: L("Search this day"), width: 150, wantsFocus: $model.wantsSearch)
            }
        } content: {
            if model.isToday { StateBar(watcher: model.watcher) }
            if model.summary.total == 0 {
                Card {
                    EmptyState(title: L("No activity recorded"),
                               note: model.isToday
                               ? L("Trace records the app, window, file and page you are using. Keep it running and check back in a few minutes.")
                               : L("Trace was not running on this day, or its records were deleted."))
                        .frame(minHeight: 260)
                }
                if model.isToday { NowCard(watcher: model.watcher) }
            } else {
                ModeBar()
                RibbonCard()
                if model.dayMode == .summary || model.dayMode == .timeline { TagTimesCard() }
                switch model.dayMode {
                case .summary:
                    Fold {
                        OutlineCard()
                        VStack(spacing: 20) {
                            if model.isToday, model.selection == nil { NowCard(watcher: model.watcher) }
                            PlanCard()
                            if model.selection == nil { GoalsCard() }
                            FocusBrief()
                        }
                        .column(width: 340)
                    }
                    RecentCard()
                case .timeline:
                    Fold {
                        OutlineCard()
                        DayColumnCard().column(width: 380)
                    }
                case .lanes:
                    GanttCard()
                case .records:
                    RecordsView()
                }
            }
        }
        .sheet(isPresented: Binding(get: { model.offlineDraft != nil }, set: { if !$0 { model.offlineDraft = nil } })) {
            if let draft = model.offlineDraft { OfflineForm(stretch: draft).environmentObject(model) }
        }
        .background {
            // Escape goes back to the whole day.
            if model.selection != nil, model.offlineDraft == nil {
                Button("") { model.selection = nil }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
        }
    }
}

// MARK: Ribbon

/// The day in one number and one ribbon, or the stretch picked and what can
/// be done with it.
private struct RibbonCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: Block?
    /// The tag under the pointer; the hours show only its part.
    @State private var pointed: Int64?
    @State private var adjusting = false
    @State private var adding = false
    /// The tag being renamed or recoloured.
    @State private var editing: Int64?

    var body: some View {
        let scale = DayScale(day: model.day, first: model.summary.first, last: model.summary.last)
        Card(padding: EdgeInsets(top: 18, leading: 24, bottom: 16, trailing: 24)) {
            VStack(alignment: .leading, spacing: 16) {
                if model.dayMode == .summary {
                    HStack(alignment: .top, spacing: 24) {
                        total.frame(minWidth: 210, maxWidth: 262, alignment: .leading)
                        HourlyChart(highlightedTag: pointed ?? model.tagFilter)
                    }
                }
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Text(L("Timeline")).font(TypeScale.heading).fixedSize()
                        if let hovered {
                            Swatch(hovered.tag, size: 8, round: true)
                            Text("\(Fmt.time(hovered.start)) – \(Fmt.time(hovered.end))").fixedSize()
                            Text(hovered.title).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                        } else if let selection = model.selection {
                            Text("\(Fmt.time(selection.start)) – \(Fmt.time(selection.end)) · \(Fmt.duration(model.scopedSummary.total))")
                                .fontWeight(.medium).foregroundStyle(Theme.accent).fixedSize()
                        } else if model.dayMode != .summary {
                            // The other views need the room for themselves.
                            Text(Fmt.duration(model.summary.total)).font(TypeScale.figure).fixedSize()
                        }
                        Spacer(minLength: 0)
                        if let selection = model.selection { actions(selection) }
                    }
                    .frame(height: 30)
                    DayRibbon(scale: scale, blocks: model.blocks, gaps: model.gaps, now: model.isToday ? model.latest : nil,
                              selection: model.selection, tagFilter: model.tagFilter,
                              onInspect: { hovered = $0 },
                              onSelect: { block in
                                  let stretch = DateInterval(start: block.start, end: block.end)
                                  model.selection = model.selection == stretch ? nil : stretch
                              },
                              onGap: { model.offlineDraft = $0 },
                              onPick: { model.selection = $0 })
                    BackgroundLanes(scale: scale)
                    if let selection = model.selection { AppStrip(interval: selection).padding(.top, 6) }
                }
                FlowLayout(spacing: 6) {
                    let summary = model.scopedSummary
                    ForEach(summary.byTag) { value in share(value, of: summary.total) }
                    IconButton(symbol: "plus", label: L("New tag")) { adding = true }
                        .popover(isPresented: $adding, arrowEdge: .bottom) { NewTagForm { adding = false }.environmentObject(model) }
                }
            }
        }
    }

    private var total: some View {
        let summary = model.summary
        // Today against yesterday up to the same time, a past day against
        // the whole day before it.
        let diff = summary.total - model.yesterdayTotal
        return VStack(alignment: .leading, spacing: 8) {
            Text(Fmt.duration(summary.total))
                .font(TypeScale.display(44))
                .tracking(-1.2)
                .lineLimit(1)
                .minimumScaleFactor(0.58)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: summary.total)
            if model.yesterdayTotal > 0, abs(diff) >= 60 {
                fact(diff > 0 ? "arrow.up.right" : "arrow.down.right", String(format: comparison(more: diff > 0), Fmt.duration(abs(diff))))
                    .fontWeight(.medium)
            }
            if let first = summary.first, let last = summary.last {
                fact("clock", "\(Fmt.time(first)) – \(Fmt.time(last))").foregroundStyle(Theme.muted)
            }
            if model.away >= 60 {
                fact("cup.and.saucer", String(format: L("away for %@"), Fmt.duration(model.away))).foregroundStyle(Theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func fact(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 18)
            Text(text).lineLimit(2)
        }
    }

    private func comparison(more: Bool) -> String {
        if model.isToday { return more ? L("%@ more than this time yesterday") : L("%@ less than this time yesterday") }
        return more ? L("%@ more than the day before") : L("%@ less than the day before")
    }

    private func actions(_ selection: DateInterval) -> some View {
        // Symbols alone where the words do not fit.
        ViewThatFits(in: .horizontal) {
            commands(selection)
            commands(selection).labelStyle(.iconOnly)
        }
    }

    private func commands(_ selection: DateInterval) -> some View {
        HStack(spacing: 8) {
            if model.canEdit(selection) {
                Menu {
                    ForEach(model.tags.filter(\.enabled)) { tag in
                        Button(tag.displayName) { model.retag(selection, as: tag) }
                    }
                } label: { Label(L("Change tag"), systemImage: "tag") }
                .menuStyle(.button)
                .buttonStyle(.trBordered)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("Give everything in this stretch one tag"))
            }
            Button { adjusting = true } label: { Label(L("Times"), systemImage: "clock") }
                .buttonStyle(.trBordered)
                .accessibilityLabel(L("Set the stretch to the minute"))
                .help(L("Set the stretch to the minute"))
                .popover(isPresented: $adjusting, arrowEdge: .bottom) {
                    StretchEditor(stretch: selection) { adjusting = false }.environmentObject(model)
                }
            if model.canEdit(selection) {
                Menu {
                    Button(L("Log time away…")) { model.offlineDraft = selection }
                        .disabled(!model.gaps.contains { $0.intersects(selection) })
                    Divider()
                    Button(L("Delete what was recorded"), role: .destructive) { model.erase(selection) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                        .background(Theme.fill, in: Circle()).contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L("More"))
            }
            Button(L("Whole day")) { model.selection = nil }.buttonStyle(.trLink).padding(.leading, 4)
        }
        .fixedSize()
    }

    /// A tag with its time: a click shows only this tag, the arrow changes
    /// its name, colour and goal.
    private func share(_ total: TagTotal, of all: TimeInterval) -> some View {
        let isOn = model.tagFilter == total.id
        return HStack(spacing: 0) {
            Button { model.tagFilter = isOn ? nil : total.id } label: {
                HStack(spacing: 7) {
                    Swatch(total.tag, size: 10, round: true)
                    Text(tagName(total.tag)).fontWeight(isOn ? .semibold : .medium).lineLimit(1)
                    Text("\(Fmt.duration(total.seconds)) · \(Int((total.seconds / max(all, 1) * 100).rounded()))%").foregroundStyle(Theme.muted)
                }
                .padding(.leading, 9)
                .padding(.trailing, total.tag == nil ? 9 : 4)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help((isOn ? L("Show all tags again") : L("Show only this tag")))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            if let id = total.tag?.id {
                Button { editing = id } label: {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                        .frame(width: 22, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Edit tag…"))
                .accessibilityLabel(String(format: L("Edit tag %@"), tagName(total.tag)))
                .popover(isPresented: Binding(get: { editing == id }, set: { if !$0 { editing = nil } }), arrowEdge: .bottom) {
                    TagQuickEditor(tagID: id) { editing = nil }.environmentObject(model)
                }
            } else {
                Button { model.showUntagged() } label: {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                        .frame(width: 22, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Without a tag this week"))
                .accessibilityLabel(L("Without a tag this week"))
            }
        }
        .background(isOn ? Palette.color(total.tag).opacity(0.16) : Theme.fill, in: Capsule())
        .overlay(Capsule(style: .circular).strokeBorder(isOn ? Palette.color(total.tag) : .clear, lineWidth: 1.5).allowsHitTesting(false))
        .opacity(model.tagFilter == nil || isOn ? 1 : 0.6)
        .onHover { inside in
            if inside { pointed = total.id } else if pointed == total.id { pointed = nil }
        }
    }
}

/// Sets the edges of the picked stretch by the clock.
private struct StretchEditor: View {
    @EnvironmentObject private var model: AppModel
    let stretch: DateInterval
    let done: () -> Void
    @State private var from = Date()
    @State private var to = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TimeSpanFields(from: $from, to: $to, day: model.dayInterval)
            HStack {
                Spacer()
                Button(L("Cancel"), action: done).keyboardShortcut(.cancelAction)
                Button(L("Show")) { model.selection = DateInterval(start: from, end: to); done() }
                    .keyboardShortcut(.defaultAction).disabled(from >= to)
            }
        }
        .padding(16)
        .onAppear { (from, to) = (stretch.start, stretch.end) }
    }
}

/// Two times of one day, side by side.
struct TimeSpanFields: View {
    @Binding var from: Date
    @Binding var to: Date
    let day: DateInterval

    var body: some View {
        HStack(spacing: 12) {
            DatePicker(L("From"), selection: $from, in: day.start...day.end, displayedComponents: .hourAndMinute)
            DatePicker(L("to"), selection: $to, in: day.start...day.end, displayedComponents: .hourAndMinute)
            Text(to > from ? Fmt.duration(to.timeIntervalSince(from)) : "–").foregroundStyle(Theme.muted)
                .frame(minWidth: 64, alignment: .leading)
        }
        // 24 hours, as everywhere else in the app.
        .environment(\.locale, Locale(identifier: "en_GB"))
        .fixedSize()
        .environment(\.locale, L10n.locale)
    }
}

/// Thin lanes under the ribbon: when sound played and when the microphone
/// was in use. Shown only when there was any.
private struct BackgroundLanes: View {
    @EnvironmentObject private var model: AppModel
    let scale: DayScale

    var body: some View {
        let sound = pieces(.audio), calls = pieces(.mic)
        if !sound.isEmpty || !calls.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                if !sound.isEmpty { lane("speaker.wave.2.fill", sound, L("When sound was playing")) }
                if !calls.isEmpty { lane("phone.fill", calls, L("When the microphone was in use")) }
            }
        }
    }

    private func lane(_ symbol: String, _ pieces: [Lane.Piece], _ label: String) -> some View {
        Lane(pieces: pieces, height: 6, radius: 3).accessibilityLabel(label)
            .overlay(alignment: .leading) {
                Image(systemName: symbol).font(.system(size: 9)).foregroundStyle(Theme.muted).offset(x: -16)
                    .help(label).accessibilityHidden(true)
            }
    }

    private func pieces(_ layer: Layer) -> [Lane.Piece] {
        model.background.filter { $0.layer == layer.rawValue && $0.duration >= 20 }.enumerated().map { index, event in
            let start = max(event.start, model.dayInterval.start), end = min(event.end, model.dayInterval.end)
            return .init(id: index, start: scale.fraction(start), length: scale.length(end.timeIntervalSince(start)),
                         color: Palette.color(model.tagger.automatic(for: event).first),
                         tip: "\(event.appName) · \(Fmt.time(start)) – \(Fmt.time(end))", opacity: 0.6)
        }
    }
}

// MARK: How to look at it

private struct ModeBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Segmented(options: DayMode.allCases.map { ($0, $0.title) }, selection: $model.dayMode)
            if let filter = model.activityFilter {
                Button { model.activityFilter = nil } label: {
                    HStack(spacing: 6) {
                        Text(filter.title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
                        Image(systemName: "xmark.circle.fill")
                    }
                    .padding(.horizontal, 10).frame(height: 28)
                    .foregroundStyle(Theme.accent)
                    .background(Theme.soft, in: Capsule())
                }
                .buttonStyle(RowFeedback(radius: 14))
                .fixedSize()
                .help(L("Clear"))
            }
            Spacer(minLength: 0)
            if model.dayMode == .records {
                Text(Fmt.records(model.scopedBlocks.reduce(0) { $0 + $1.events.count }))
                    .font(TypeScale.caption).foregroundStyle(Theme.muted).fixedSize()
            } else if model.dayMode == .lanes {
                Segmented(options: [(false, L("By tag")), (true, L("By app"))],
                          selection: Binding(get: { model.grouping == .app }, set: { model.grouping = $0 ? .app : .tag }))
            }
        }
    }
}

// MARK: Now

/// What is happening at this moment: the app in front and the next event of
/// the calendar.
private struct NowCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var watcher: ActivityWatcher

    var body: some View {
        Card(padding: .hv(18, 16)) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("Now")).font(TypeScale.heading)
                current
                if let counting = model.countingNow(in: model.events) {
                    HStack(spacing: 12) {
                        Swatch(counting.tag, size: 8, round: true).frame(width: 30)
                        CountingRow(counting: counting, summary: model.summary)
                    }
                }
                if let next = nextEvent {
                    HStack(spacing: 8) {
                        Circle().fill(next.color.map(Color.init(rgb:)) ?? Theme.muted).frame(width: 8, height: 8).frame(width: 30)
                        Text(String(format: L("Next: %@ at %@"), next.title, Fmt.time(next.start))).lineLimit(1)
                    }
                    .foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var current: some View {
        if watcher.isPaused {
            HStack(spacing: 12) {
                Image(systemName: "pause.circle.fill").font(.system(size: 24)).foregroundStyle(Theme.muted).frame(width: 30)
                Text(L("Recording is paused")).fontWeight(.semibold)
                Spacer(minLength: 8)
                Button(L("Resume")) { watcher.isPaused = false }.buttonStyle(.trBordered)
            }
        } else if let sample = watcher.current {
            SwiftUI.TimelineView(.periodic(from: .now, by: 30)) { context in
                line(sample.bundleID, sample.appName, sample.title, watcher.currentSince.map { context.date.timeIntervalSince($0) })
            }
        } else if let last = model.events.last(where: { $0.layer == Layer.front.rawValue }) {
            // Trace itself is in front: show what came before it.
            line(last.bundleID, last.appName, last.title.isEmpty ? String(format: L("Last seen at %@"), Fmt.time(last.end)) : last.title, last.duration)
        } else {
            Text(L("Nothing in front right now")).foregroundStyle(Theme.muted)
        }
    }

    private func line(_ bundleID: String, _ name: String, _ detail: String, _ seconds: TimeInterval?) -> some View {
        HStack(spacing: 12) {
            AppIcon(bundleID: bundleID, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.semibold).lineLimit(1)
                if !detail.isEmpty {
                    Text(detail).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let seconds { Text(Fmt.duration(max(60, seconds))).foregroundStyle(Theme.muted) }
        }
        .accessibilityElement(children: .combine)
    }

    private var nextEvent: CalendarEntry? {
        guard model.hasCalendar else { return nil }
        let now = Date()
        guard now < model.dayInterval.end else { return nil }
        return model.calendarEntries(in: DateInterval(start: now, end: model.dayInterval.end))
            .filter { !$0.allDay && $0.start > now }
            .min { $0.start < $1.start }
    }
}

// MARK: Recent activity

/// The latest records, newest first, each with its tag one click away.
private struct RecentCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let rows = Array(model.filteredEvents.filter { $0.duration >= 5 && $0.end > model.scope.start && $0.start < model.scope.end }.suffix(8).reversed())
        Card(padding: EdgeInsets(top: 16, leading: 12, bottom: 8, trailing: 12)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(L("Activity log")).font(TypeScale.heading)
                    Spacer()
                    Button(L("View all")) { model.dayMode = .records }.buttonStyle(.trLink)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                if rows.isEmpty { Text(L("No matching records")).foregroundStyle(Theme.muted).padding(8) }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, event in
                    if index > 0 { Hairline().padding(.horizontal, 8) }
                    RecentRow(event: event)
                }
            }
        }
    }
}

private struct RecentRow: View {
    @EnvironmentObject private var model: AppModel
    let event: ActivityEvent

    var body: some View {
        HStack(spacing: 12) {
            Button { if let id = event.id { model.showRecord(id) } } label: {
                HStack(spacing: 12) {
                    Text(Fmt.time(event.start)).foregroundStyle(Theme.muted).frame(width: 44, alignment: .leading)
                    AppIcon(bundleID: event.bundleID, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.headline).fontWeight(.medium).lineLimit(1)
                        if let detail = event.detail {
                            Text(detail).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .padding(.leading, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowFeedback())
            .help(L("Show records"))
            Menu {
                ForEach(model.tags.filter(\.enabled)) { tag in Button(tag.displayName) { model.retag([event], as: tag) } }
            } label: { TagChip(tag: model.tagger.primary(for: event), round: true) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help(L("Change tag"))
            Text(Fmt.duration(event.duration)).foregroundStyle(Theme.muted).frame(width: 64, alignment: .trailing).padding(.trailing, 8)
        }
    }
}

// MARK: Plan

/// Each event of the calendar beside what was done during it.
private struct PlanCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let scope = model.scope
        let entries = model.hasCalendar ? model.calendarEntries(in: model.dayInterval)
            .filter { !$0.allDay && $0.end > scope.start && $0.start < scope.end }
            .sorted { $0.start < $1.start } : []
        if !entries.isEmpty {
            Card(padding: .hv(18, 16)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Plan and reality")).font(TypeScale.heading)
                        .help(L("What the calendar had, and what you did at that time"))
                    VStack(spacing: 2) { ForEach(Array(entries.enumerated()), id: \.offset) { row($0.element) } }.padding(.horizontal, -6)
                }
            }
        }
    }

    private func row(_ entry: CalendarEntry) -> some View {
        let span = DateInterval(start: entry.start, end: max(entry.end, entry.start + 60))
        let isAhead = entry.start > model.latest
        let summary = isAhead ? DaySummary() : model.calendarSummary(during: span)
        return Button { model.selection = model.selection == span ? nil : span } label: {
            HStack(alignment: .top, spacing: 10) {
                Capsule().fill(entry.color.map(Color.init(rgb:)) ?? Theme.muted).frame(width: 3, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.title).fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 6)
                        Text("\(Fmt.time(entry.start)) – \(Fmt.time(entry.end))").foregroundStyle(Theme.muted).fixedSize()
                    }
                    HStack(spacing: 5) {
                        if isAhead {
                            Text(L("still ahead"))
                        } else if let top = summary.byTag.first, summary.total >= 60 {
                            Swatch(top.tag, size: 7, round: true)
                            Text([tagName(top.tag), summary.byApp.first?.appName, Fmt.duration(summary.total)]
                                .compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
                        } else {
                            Text(L("nothing recorded"))
                        }
                    }
                    .font(TypeScale.caption).foregroundStyle(Theme.muted)
                }
            }
            .padding(.hv(6, 6))
            .background(model.selection == span ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(RowFeedback())
        .disabled(isAhead)
        .help(L("Look at this part of the day"))
    }
}

// MARK: Focus

private struct FocusBrief: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let focus = model.scopedFocus
        let away = model.selection.map { max(0, $0.duration - model.scopedSummary.total) } ?? model.away
        Card(padding: .hv(18, 16)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("Focus")).font(TypeScale.heading)
                    Spacer()
                    if model.selection == nil { Button(L("Details")) { model.pane = .focus }.buttonStyle(.trLink) }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], alignment: .leading, spacing: 14) {
                    Stat(title: L("Deep work"), value: Fmt.duration(focus.deepSeconds),
                         detail: focus.deepCount > 0 ? String(format: L("%d stretches"), focus.deepCount) : L("none yet"))
                        .help(L("Stretches with at least 25 minutes of focus work, short interruptions not counted"))
                    Stat(title: L("App switches"), value: "\(focus.switches)",
                         detail: focus.switchesPerHour > 0 ? String(format: L("%.0f per hour"), focus.switchesPerHour) : "")
                    Stat(title: L("Longest stretch"), value: focus.longestDeep > 0 ? Fmt.duration(focus.longestDeep) : "–")
                    Stat(title: L("Away"), value: Fmt.duration(away))
                }
            }
        }
    }
}

// MARK: Outline

/// Where the time went: tag › app › file or site › page, each level
/// expandable.
private struct OutlineCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var collapsed: Set<String> = []
    @State private var opened: Set<String> = []

    private struct Row: Identifiable {
        let node: TreeNode
        let level: Int
        let isOpen: Bool
        var id: String { node.id }
    }

    var body: some View {
        let nodes = model.tree(model.grouping.tree, in: model.scope)
        let peak = nodes.map(\.seconds).max() ?? 1
        Card(padding: EdgeInsets(top: 16, leading: 12, bottom: 12, trailing: 12)) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L("Where the time went")).font(TypeScale.heading).help(hint)
                        Spacer()
                        if model.grouping == .project {
                            Button(L("Manage projects")) { model.tagSection = .projects; model.pane = .tags }.buttonStyle(.trLink)
                        }
                    }
                    Picker(L("Group by"), selection: $model.grouping) {
                        Text(L("Tags")).tag(DayGrouping.tag)
                        Text(L("Apps")).tag(DayGrouping.app)
                        Text(L("Documents and sites")).tag(DayGrouping.document)
                        Text(L("Projects")).tag(DayGrouping.project)
                    }
                    .labelsHidden().pickerStyle(.segmented).controlSize(.large)
                }
                .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
                if nodes.isEmpty {
                    Text(model.grouping == .project ? L("No files were open in this period, so there are no projects to show.")
                                                    : L("No matching records"))
                        .foregroundStyle(Theme.muted).padding(8)
                }
                ForEach(flatten(nodes, level: 0)) { row in
                    OutlineRow(node: row.node, level: row.level, isOpen: row.isOpen,
                               fraction: row.node.seconds / peak) { toggle(row) }
                }
            }
        }
    }

    private var hint: String {
        switch model.grouping {
        case .tag: return L("Expand level by level: tag › app › file or site › page")
        case .app: return L("Expand level by level: app › file or site › page")
        case .document: return L("Files and sites, whichever app they were open in")
        case .project: return L("Projects are found from the folder each file is in")
        }
    }

    /// By tag the first level starts open; everything else starts closed.
    private func isOpen(_ node: TreeNode, level: Int) -> Bool {
        level == 0 && model.grouping == .tag ? !collapsed.contains(node.id) : opened.contains(node.id)
    }

    private func flatten(_ nodes: [TreeNode], level: Int) -> [Row] {
        nodes.flatMap { node -> [Row] in
            let open = node.children != nil && isOpen(node, level: level)
            return [Row(node: node, level: level, isOpen: open)] + (open ? flatten(node.children ?? [], level: level + 1) : [])
        }
    }

    private func toggle(_ row: Row) {
        guard row.node.children != nil else { return }
        if row.level == 0, model.grouping == .tag {
            if row.isOpen { collapsed.insert(row.id) } else { collapsed.remove(row.id) }
        } else {
            if row.isOpen { opened.remove(row.id) } else { opened.insert(row.id) }
        }
    }
}

private struct OutlineRow: View {
    @EnvironmentObject private var model: AppModel
    let node: TreeNode
    let level: Int
    let isOpen: Bool
    let fraction: Double
    let toggle: () -> Void
    @State private var hovering = false
    @State private var renames = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMono: Bool { node.kind == .file || node.kind == .web }
    private var projectID: String? { node.kind == .project ? String(node.id.dropFirst("project-".count)) : nil }

    /// The records this row sums up.
    private var filter: ActivityFilter? {
        switch node.kind {
        case .app: return node.bundleID.map { .app($0, node.label) }
        case .file: return .file((node.label as NSString).expandingTildeInPath)
        case .web: return .site(node.label)
        case .project: return projectID.map { .project($0, node.label) }
        default: return nil
        }
    }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .opacity(node.children == nil ? 0 : 1)
                    .frame(width: 11)
                icon
                Text(node.kind == .tag ? tagName(node.tag) : node.label)
                    .font(isMono ? Theme.mono : .system(size: 13))
                    .fontWeight(level == 0 ? .semibold : (level == 1 ? .medium : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Meter(fraction: fraction, color: Palette.color(node.tag), height: 4).frame(width: 72)
                Text(Fmt.duration(node.seconds))
                    .fontWeight(level == 0 ? .semibold : (level == 1 ? .medium : .regular))
                    .foregroundStyle(level < 2 ? Theme.ink : Theme.muted)
                    .frame(width: 78, alignment: .trailing)
                // One click from a figure to the records behind it.
                Button { if let filter { model.showRecords(filter: filter) } } label: {
                    Image(systemName: "list.bullet").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(hovering ? Theme.accent : Theme.muted)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Show records"))
                .accessibilityLabel(L("Show records"))
                .opacity(filter == nil ? 0 : 1)
                .disabled(filter == nil)
            }
            .padding(EdgeInsets(top: 0, leading: 8 + CGFloat(level) * 22, bottom: 0, trailing: 4))
            .frame(minHeight: 32)
            .background(hovering ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isOpen)
        .contextMenu {
            if let filter { Button(L("Show records")) { model.showRecords(filter: filter) } }
            if node.kind == .tag {
                Button(L("Show only this tag")) { model.tagFilter = node.tag?.id ?? 0 }
                if let id = node.tag?.id { Button(L("Edit tag…")) { model.showTagPage(id) } }
            }
            if node.kind == .app, let bundleID = node.bundleID, bundleID != ActivityEvent.offlineBundleID {
                Button(L("Make a rule…")) {
                    model.ruleDraft = RuleDraft(tagID: node.tag?.id, conditions: [RuleCondition(field: .app, op: .equals, value: bundleID)])
                }
            }
            if node.kind == .web {
                Button(L("Make a rule…")) {
                    model.ruleDraft = RuleDraft(tagID: node.tag?.id, conditions: [RuleCondition(field: .url, op: .contains, value: node.label)])
                }
                ProjectSiteMenu(site: node.label)
            }
            if let projectID {
                Button(L("Rename…")) { renames = true }
                ProjectMergeMenu(id: projectID)
            }
        }
        .sheet(isPresented: $renames) {
            if let projectID { ProjectNameEditor(id: projectID, name: node.label).environmentObject(model) }
        }
    }

    @ViewBuilder private var icon: some View {
        switch node.kind {
        case .tag: Swatch(node.tag, size: 11, round: true)
        case .app: AppIcon(bundleID: node.bundleID ?? "", size: 20)
        case .file: glyph("doc")
        case .web: glyph("globe")
        case .page: glyph("doc.text")
        case .window: glyph("macwindow")
        case .project:
            Image(systemName: "folder.fill").font(.system(size: 12)).foregroundStyle(Palette.color(node.tag)).frame(width: 14)
        }
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 14)
    }
}

// MARK: Time away

/// Writes down what was done away from the Mac.
struct OfflineForm: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let stretch: DateInterval
    @State private var title = ""
    @State private var tagID: Int64?
    @State private var from = Date()
    @State private var to = Date()
    @FocusState private var typing: Bool

    static var ideas: [String] { [L("Meeting"), L("Reading"), L("Meal"), L("Exercise"), L("On the way")] }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L("Log time away")).font(.system(size: 17, weight: .semibold))
                .help(L("Only the parts in which nothing was recorded are filled in."))
            TimeSpanFields(from: $from, to: $to, day: model.dayInterval)
            VStack(alignment: .leading, spacing: 8) {
                TextField(L("What did you do?"), text: $title).textFieldStyle(.roundedBorder).controlSize(.large).focused($typing)
                FlowLayout(spacing: 6) {
                    ForEach(Self.ideas, id: \.self) { idea in
                        Button(idea) { title = idea }.buttonStyle(TRButtonStyle(kind: .bordered, height: 24)).font(TypeScale.caption)
                    }
                }
            }
            FlowLayout(spacing: 6) {
                ForEach(model.tags.filter(\.enabled)) { tag in
                    TagChoice(tag: tag, isOn: tag.id == tagID) { tagID = tagID == tag.id ? nil : tag.id }
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) {
                    model.logOffline(DateInterval(start: from, end: to), title: title, tag: model.tags.first { $0.id == tagID })
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(from >= to || (title.trimmingCharacters(in: .whitespaces).isEmpty && tagID == nil))
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            (from, to) = (stretch.start, min(stretch.end, max(model.latest, stretch.start)))
            typing = true
        }
    }
}
