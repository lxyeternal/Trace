import AppKit
import SwiftUI
import TraceCore

/// Every record of the stretch picked, grouped by what came after what, with
/// an inspector for the ones selected.
struct RecordsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var opened: Set<Date> = []
    @State private var collapsed: Set<Date> = []
    /// Where a range selected with Shift begins.
    @State private var anchor: Int64?
    @FocusState private var focused: Bool
    @Environment(\.pageWidth) private var pageWidth

    private var isFiltered: Bool {
        model.activityFilter != nil || model.tagFilter != nil || !model.query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        let blocks = model.scopedBlocks
        let picked = model.selectedEvents
        VStack(alignment: .leading, spacing: 20) {
            // Folded, the details come first: below a long list they would be
            // out of sight.
            if pageWidth < 860, !picked.isEmpty { RecordsInspector(events: picked) }
            Fold {
                Card(padding: EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)) {
                    VStack(spacing: 0) {
                        if blocks.isEmpty {
                            Text(L("No matching records")).foregroundStyle(Theme.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
                        }
                        ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                            if !isFiltered, index > 0 {
                                let from = blocks[index - 1].end
                                if block.start.timeIntervalSince(from) >= 300 { AwayRow(from: from, to: block.start) }
                            }
                            group(block, blocks: blocks)
                        }
                    }
                }
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .onKeyPress(.upArrow) { step(-1, blocks) }
                .onKeyPress(.downArrow) { step(1, blocks) }
                .onDeleteCommand { model.delete(model.selectedEvents) }
                if pageWidth >= 860 { RecordsInspector(events: picked).frame(width: 330) }
            }
        }
    }

    // MARK: Which groups are open

    /// The group of the selected record is open, or else the latest one.
    private func isOpen(_ block: Block, blocks: [Block]) -> Bool {
        if opened.contains(block.start) { return true }
        if collapsed.contains(block.start) { return false }
        if block.events.contains(where: { $0.id.map(model.selectedIDs.contains) ?? false }) { return true }
        return model.selectedIDs.isEmpty && (block.start == blocks.last?.start || isFiltered && blocks.count <= 12)
    }

    private func toggle(_ block: Block, isOpen: Bool) {
        if isOpen {
            opened.remove(block.start)
            collapsed.insert(block.start)
        } else {
            collapsed.remove(block.start)
            opened.insert(block.start)
        }
    }

    /// Records of a few seconds are only noise in the list.
    private func rows(_ block: Block) -> [ActivityEvent] {
        block.events.filter { $0.duration >= 3 || ($0.id.map(model.selectedIDs.contains) ?? false) }
    }

    // MARK: Selecting

    private func pick(_ event: ActivityEvent, _ blocks: [Block]) {
        guard let id = event.id else { return }
        focused = true
        let keys = NSEvent.modifierFlags
        if keys.contains(.shift), let anchor {
            let order = blocks.flatMap(rows).compactMap(\.id)
            if let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: id) {
                model.selectedIDs = Set(order[min(a, b)...max(a, b)])
                return
            }
        }
        if keys.contains(.command) {
            if model.selectedIDs.remove(id) == nil { model.selectedIDs.insert(id) }
        } else {
            model.selectedIDs = [id]
        }
        anchor = id
    }

    private func step(_ delta: Int, _ blocks: [Block]) -> KeyPress.Result {
        let order = blocks.filter { isOpen($0, blocks: blocks) }.flatMap(rows).compactMap(\.id)
        guard !order.isEmpty else { return .ignored }
        let current = order.firstIndex { model.selectedIDs.contains($0) }
        let next = min(max((current ?? (delta > 0 ? -1 : order.count)) + delta, 0), order.count - 1)
        model.selectedIDs = [order[next]]
        anchor = order[next]
        return .handled
    }

    private func group(_ block: Block, blocks: [Block]) -> some View {
        let isOpen = isOpen(block, blocks: blocks)
        let rows = rows(block)
        return VStack(spacing: 0) {
            Button { toggle(block, isOpen: isOpen) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 12)
                    Text("\(Fmt.time(block.start)) – \(Fmt.time(block.end))").foregroundStyle(Theme.muted)
                        .frame(width: 100, alignment: .leading)
                    Capsule().fill(Palette.color(block.tag)).frame(width: 4, height: 18)
                    Text(tagName(block.tag)).fontWeight(.semibold).lineLimit(1).fixedSize()
                    Text(block.title).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    if !model.devices.isEmpty { Badge(text: model.deviceName(forDevice: block.device)) }
                    Spacer(minLength: 8)
                    Text(Fmt.records(rows.count)).font(TypeScale.caption).foregroundStyle(Theme.muted).fixedSize()
                    Text(Fmt.duration(block.duration)).fontWeight(.semibold).frame(minWidth: 64, alignment: .trailing)
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowFeedback())
            .contextMenu {
                Button(L("Select all of these")) {
                    model.selectedIDs = Set(block.events.compactMap(\.id))
                    anchor = block.events.first?.id
                }
            }
            if isOpen {
                if Set(rows.map(\.bundleID)).count > 1 {
                    AppStrip(interval: DateInterval(start: block.start, end: block.end)).padding(.leading, 26).padding(.bottom, 6)
                }
                VStack(spacing: 2) {
                    ForEach(rows) { event in
                        RecordRow(event: event, isSelected: event.id.map(model.selectedIDs.contains) ?? false) { pick(event, blocks) }
                    }
                }
                .padding(.bottom, 8)
            }
            Hairline()
        }
    }
}

/// Time nothing was recorded, with a way to say what it was.
private struct AwayRow: View {
    @EnvironmentObject private var model: AppModel
    let from: Date
    let to: Date

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 12, height: 1)
                Text("\(Fmt.time(from)) – \(Fmt.time(to))").foregroundStyle(Theme.muted).frame(width: 100, alignment: .leading)
                Capsule().strokeBorder(Theme.faint, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 4, height: 18)
                Text(L("Away")).foregroundStyle(Theme.muted)
                Text(note).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 8)
                if let gap = model.gaps.first(where: { $0.start < to && $0.end > from }) {
                    Button(L("Log")) { model.offlineDraft = gap }.buttonStyle(.trLink)
                        .help(L("Write down what you did in this time"))
                }
                Text(Fmt.duration(to.timeIntervalSince(from))).foregroundStyle(Theme.muted).frame(minWidth: 64, alignment: .trailing)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 40)
            Hairline()
        }
    }

    /// What was going on while nothing was typed or clicked: sound that kept
    /// playing, a call, or nothing at all.
    private var note: String {
        let during = model.background.filter { $0.end > from && $0.start < to && min($0.end, to).timeIntervalSince(max($0.start, from)) >= 30 }
        let calls = Set(during.filter { $0.layer == Layer.mic.rawValue }.map(\.appName)).sorted()
        let sound = Set(during.filter { $0.layer == Layer.audio.rawValue }.map(\.appName)).sorted()
        if !calls.isEmpty { return String(format: L("no input, on a call in %@"), calls.joined(separator: L(", "))) }
        if !sound.isEmpty { return String(format: L("no input, %@ was playing"), sound.joined(separator: L(", "))) }
        return L("no keyboard or mouse input")
    }
}

private struct RecordRow: View {
    @EnvironmentObject private var model: AppModel
    let event: ActivityEvent
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    /// What a menu opened on this row acts on: all that is selected when the
    /// row is part of it.
    private var targets: [ActivityEvent] { isSelected ? model.selectedEvents : [event] }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(Fmt.time(event.start)).foregroundStyle(Theme.muted).frame(width: 44, alignment: .leading)
                AppIcon(bundleID: event.bundleID, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.headline).fontWeight(.medium).lineLimit(1)
                    if let detail = event.detail {
                        Text(detail).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    ForEach(model.tagger.tags(for: event).prefix(2)) { tag in TagChip(tag: tag, round: true) }
                }
                Text(Fmt.duration(event.duration)).foregroundStyle(Theme.muted).frame(width: 60, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 46)
            .background(isSelected ? Theme.soft : (hovering ? Theme.hover : .clear),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(alignment: .leading) {
                if isSelected { Capsule().fill(Theme.accent).frame(width: 3, height: 22).offset(x: 1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 12)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Menu(L("Change tag")) {
                ForEach(model.tags.filter(\.enabled)) { tag in Button(tag.displayName) { model.retag(targets, as: tag) } }
            }
            if targets.contains(where: model.hasManualTag) {
                Button(L("Back to automatic tags")) { model.clearTags(of: targets) }
            }
            if targets.count == 1, !event.isOffline {
                Button(L("Make a rule…")) { model.ruleDraft = model.draft(for: event, tag: model.tagger.primary(for: event)) }
            }
            if model.canMerge(targets) { Button(L("Merge into one")) { model.merge(targets) } }
            if targets.contains(where: model.canEdit) {
                Divider()
                Button(targets.count == 1 ? L("Delete this record") : L("Delete these records"), role: .destructive) { model.delete(targets) }
            }
        }
    }
}

// MARK: Inspector

/// Details of what is selected, and everything that can be put right.
struct RecordsInspector: View {
    let events: [ActivityEvent]

    var body: some View {
        if events.count > 1 {
            BatchInspector(events: events)
        } else if let event = events.first {
            RecordInspector(event: event).id(event.id)
        } else {
            Card(padding: .hv(20, 18)) {
                EmptyState(title: L("Click a record to change it"), note: "", symbol: "cursorarrow.click")
                    .frame(height: 180)
                    .help(L("Hold ⌘ or ⇧ to select several"))
            }
        }
    }
}

/// Several records at once.
private struct BatchInspector: View {
    @EnvironmentObject private var model: AppModel
    let events: [ActivityEvent]

    var body: some View {
        Card(padding: .hv(18, 18)) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: L("%d records selected"), events.count)).font(TypeScale.heading)
                    Text("\(Fmt.time(events.first?.start ?? Date())) – \(Fmt.time(events.map(\.end).max() ?? Date())) · "
                         + Fmt.duration(events.reduce(0) { $0 + $1.duration }))
                        .font(TypeScale.caption).foregroundStyle(Theme.muted)
                }
                VStack(alignment: .leading, spacing: 8) {
                    FlowLayout(spacing: 6) {
                        ForEach(model.tags.filter(\.enabled)) { tag in
                            TagChoice(tag: tag, isOn: events.allSatisfy { model.tagger.primary(for: $0)?.id == tag.id }) {
                                model.retag(events, as: tag)
                            }
                        }
                    }
                    if events.contains(where: model.hasManualTag) {
                        Button(L("Back to automatic tags")) { model.clearTags(of: events) }.buttonStyle(.trLink)
                    }
                }
                Hairline()
                HStack(spacing: 8) {
                    Button(L("Merge into one")) { model.merge(events) }.buttonStyle(.trBordered).disabled(!model.canMerge(events))
                        .help(L("Records can be merged when nothing else lies between them"))
                    Spacer(minLength: 0)
                    Button(role: .destructive) { model.delete(events) } label: { Label(L("Delete"), systemImage: "trash") }
                        .buttonStyle(.trBordered).disabled(!events.contains(where: model.canEdit))
                }
            }
        }
    }
}

private struct RecordInspector: View {
    @EnvironmentObject private var model: AppModel
    let event: ActivityEvent
    @State private var name = ""
    @State private var from = Date()
    @State private var to = Date()
    @State private var splitsAt = Date()
    @State private var splitting = false

    /// The times as typed; a minute left alone keeps its seconds.
    private var edited: DateInterval? {
        func exact(_ new: Date, _ old: Date) -> Date { Fmt.time(new) == Fmt.time(old) ? old : new }
        let start = exact(from, event.start), end = exact(to, event.end)
        return start < end ? DateInterval(start: start, end: end) : nil
    }

    private var timeChanged: Bool { Fmt.time(from) != Fmt.time(event.start) || Fmt.time(to) != Fmt.time(event.end) }

    var body: some View {
        Card(padding: .hv(18, 18)) {
            VStack(alignment: .leading, spacing: 16) {
                heading
                facts
                Hairline()
                tags
                if model.canEdit(event) {
                    Hairline()
                    times
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: event.start) { load() }
        .onChange(of: event.end) { load() }
    }

    private func load() {
        name = event.title
        (from, to) = (event.start, event.end)
        splitsAt = event.start + event.duration / 2
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 12) {
            AppIcon(bundleID: event.bundleID, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                if event.isOffline, model.canEdit(event) {
                    TextField(L("What did you do?"), text: $name)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.renameOffline(event, to: name) }
                } else {
                    Text(event.title.isEmpty ? event.appName : event.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
                // This Mac's records show their times below, where they can be changed.
                if !model.canEdit(event) {
                    Text("\(Fmt.time(event.start)) – \(Fmt.time(event.end)) · \(Fmt.duration(event.duration))")
                        .font(TypeScale.caption).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var facts: some View {
        let same = model.events.filter { sameItem($0, event) }
        return Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 7) {
            if !event.isOffline { field(L("App")) { Text(event.appName) } }
            field(L("Type")) { Text(event.kindName) }
            if !model.devices.isEmpty { field(L("Mac")) { Text(model.deviceName(for: event)) } }
            if let block = model.blocks.first(where: { block in block.events.contains { $0.id == event.id } }) {
                field(L("Session")) { Text("\(tagName(block.tag)) · \(Fmt.time(block.start)) – \(Fmt.time(block.end))") }
            }
            if let project = model.projects.project(for: event) { field(L("Project")) { Text(project.name) } }
            if let path = event.path, !path.isEmpty {
                field(L("Path")) { Text(Analyzer.abbreviate(path)).font(Theme.mono).textSelection(.enabled).lineLimit(4) }
            }
            if event.url != nil, let detail = event.detail {
                field(L("URL")) { Text(detail).font(Theme.mono).textSelection(.enabled).lineLimit(4) }
            }
            if same.count > 1 {
                field(model.isToday ? L("Today") : L("That day")) {
                    Text(String(format: L("Seen %1$d times, %2$@ in total"), same.count, Fmt.duration(same.reduce(0) { $0 + $1.duration })))
                }
            }
        }
        .font(TypeScale.caption)
    }

    private var tags: some View {
        let tags = model.tagger.tags(for: event)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Tags")).fontWeight(.semibold)
                Spacer()
                if model.hasManualTag(event) {
                    Button(L("Back to automatic")) { model.clearTags(of: [event]) }.buttonStyle(.trLink).font(TypeScale.caption)
                }
            }
            FlowLayout(spacing: 6) {
                ForEach(tags) { tag in
                    HStack(spacing: 6) {
                        Swatch(tag, size: 8, round: true)
                        Text(tag.displayName)
                        if !model.tagger.isManual(tag, for: event) {
                            Text(L("auto")).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                        Button { model.removeTag(tag, from: event) } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(Theme.muted)
                                .frame(width: 20, height: 20).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(format: L("Remove tag %@"), tag.displayName))
                    }
                    .padding(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 4))
                    .background(Palette.color(tag).opacity(0.14), in: Capsule())
                }
                Menu {
                    ForEach(model.tags.filter(\.enabled)) { tag in Button(tag.displayName) { model.retag([event], as: tag) } }
                    Divider()
                    Menu(L("Add a second tag")) {
                        ForEach(model.tags.filter { tag in tag.enabled && !tags.contains { $0.id == tag.id } }) { tag in
                            Button(tag.displayName) { model.addTag(tag, to: event) }
                        }
                    }
                } label: {
                    Label(tags.isEmpty ? L("Add tag") : L("Change"), systemImage: "tag").padding(.horizontal, 10).frame(height: 26)
                        .background(Theme.fill, in: Capsule()).contentShape(Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            if !event.isOffline {
                Button { model.ruleDraft = model.draft(for: event, tag: tags.first) } label: {
                    Label(L("Tag things like this automatically…"), systemImage: "wand.and.stars")
                }
                .buttonStyle(.trLink)
                .font(TypeScale.caption)
            }
        }
    }

    private var times: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Time")).fontWeight(.semibold)
            TimeSpanFields(from: $from, to: $to, day: model.dayInterval)
            if timeChanged {
                HStack(spacing: 8) {
                    Button(L("Change time")) { if let edited { model.setTime(of: event, start: edited.start, end: edited.end) } }
                        .buttonStyle(TRButtonStyle(kind: .prominent, height: 28)).disabled(edited == nil)
                    Button(L("Cancel"), action: load).buttonStyle(TRButtonStyle(kind: .bordered, height: 28))
                }
            }
            HStack(spacing: 8) {
                Button { splitting = true } label: { Label(L("Split…"), systemImage: "scissors") }
                    .buttonStyle(TRButtonStyle(kind: .bordered, height: 28))
                    .disabled(event.duration < 120)
                    .popover(isPresented: $splitting, arrowEdge: .bottom) { splitter }
                Spacer(minLength: 0)
                Button(role: .destructive) { model.delete([event]) } label: { Label(L("Delete"), systemImage: "trash") }
                    .buttonStyle(TRButtonStyle(kind: .bordered, height: 28))
            }
        }
    }

    private var splitter: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Split in two at")).fontWeight(.semibold)
            Slider(value: Binding(get: { splitsAt.timeIntervalSince(event.start) }, set: { splitsAt = event.start + $0 }),
                   in: 1...max(2, event.duration - 1))
                .accessibilityValue(Fmt.time(splitsAt))
            HStack {
                Text("\(Fmt.time(event.start)) – \(Fmt.time(splitsAt))")
                Spacer()
                Text("\(Fmt.time(splitsAt)) – \(Fmt.time(event.end))")
            }
            .foregroundStyle(Theme.muted)
            HStack {
                Spacer()
                Button(L("Cancel")) { splitting = false }.keyboardShortcut(.cancelAction)
                Button(L("Split")) { splitting = false; model.split(event, at: splitsAt) }.keyboardShortcut(.defaultAction)
            }
        }
        .monospacedDigit()
        .padding(16)
        .frame(width: 300)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder value: () -> Content) -> some View {
        GridRow {
            Text(label).foregroundStyle(Theme.muted).fixedSize().gridColumnAlignment(.leading)
            value().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sameItem(_ a: ActivityEvent, _ b: ActivityEvent) -> Bool {
        guard a.bundleID == b.bundleID else { return false }
        if let path = b.path, !path.isEmpty { return a.path == path }
        if let url = b.url, !url.isEmpty { return a.url == url }
        return a.title == b.title
    }
}

/// Lays children out in rows that are always full: as many columns as fit,
/// preferably a number that divides the children evenly, and the children of a
/// shorter row are wider. There is never an empty place at the end.
struct EvenRows: Layout {
    var spacing: CGFloat = 8
    var minColumns = 1
    var maxColumns = 4
    /// Rows share out whatever height is offered.
    var fills = false

    static func columns(count: Int, fitting: Int) -> Int {
        guard count > 1, fitting > 1 else { return 1 }
        let most = min(count, fitting)
        return stride(from: most, through: 2, by: -1).first { count % $0 == 0 } ?? most
    }

    /// How many children go in each row, the fuller rows first.
    static func rows(count: Int, columns: Int) -> [Int] {
        guard count > 0 else { return [] }
        let rows = (count + columns - 1) / columns
        return (0..<rows).map { count / rows + ($0 < count % rows ? 1 : 0) }
    }

    private struct Row { var range: Range<Int>; var width: CGFloat; var height: CGFloat }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let fitting = width.isFinite ? Int((width + spacing) / (widest + spacing)) : maxColumns
        let columns = Self.columns(count: subviews.count, fitting: min(maxColumns, max(minColumns, fitting)))
        var first = 0
        return Self.rows(count: subviews.count, columns: columns).map { count in
            let each = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let range = first..<(first + count)
            first += count
            let height = subviews[range].map { $0.sizeThatFits(ProposedViewSize(width: each, height: nil)).height }.max() ?? 0
            return Row(range: range, width: each, height: height)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + spacing } - spacing
        let width = proposal.width.map { $0.isFinite ? $0 : ideal } ?? ideal
        let rows = arrange(width: max(0, width), subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        guard fills, let offered = proposal.height, offered.isFinite else { return CGSize(width: max(0, width), height: height) }
        return CGSize(width: max(0, width), height: max(height, offered))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        let used = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        let extra = fills ? max(0, bounds.height - used) / CGFloat(max(1, rows.count)) : 0
        var y = bounds.minY
        for row in rows {
            for (column, index) in row.range.enumerated() {
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (row.width + spacing), y: y),
                                      proposal: ProposedViewSize(width: row.width, height: row.height + extra))
            }
            y += row.height + extra + spacing
        }
    }
}

/// Lays children out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, point) in result.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + rowHeight), points)
    }
}
