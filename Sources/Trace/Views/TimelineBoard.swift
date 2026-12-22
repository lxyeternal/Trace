import AppKit
import SwiftUI
import TraceCore

/// How the Timeline page lays out the day.
enum TimelineLayout: String, CaseIterable {
    case hours, list

    var title: String { self == .hours ? L("24 hours") : L("List") }
}

/// The day from top to bottom, hour by hour, and side by side in columns all
/// that went on: the app in front on each Mac, the pages and files in it, the
/// windows on screen, sound, calls and the calendar.
struct TimelineBoard: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("timelineHourHeight") private var hourHeight = 96.0
    /// Not observed here: moving the pointer redraws the line, not the day.
    @State private var pointer = Pointer()
    @State private var scroller = Scroller()
    @State private var opened: Opened?

    private static let heights: [Double] = [48, 72, 96, 144, 240, 480, 960]
    private static let gutter: CGFloat = 56

    final class Pointer: ObservableObject {
        @Published var y: CGFloat?
    }

    struct Item {
        let start: Date, end: Date
        let color: Color
        let title: String
        var detail = ""
        var bundleID: String?
        var host: String?
        var events: [ActivityEvent] = []
        var gap: DateInterval?
        var isDimmed = false
        /// Place among those that overlap it.
        var lane = 0, lanes = 1
    }

    struct Column: Identifiable {
        enum Look { case strong, soft, strip }
        let id: String
        let title: String
        let symbol: String
        let weight: CGFloat
        let look: Look
        var items: [Item]
    }

    private struct Opened: Identifiable {
        let id = UUID()
        let events: [ActivityEvent]
        let rect: CGRect
    }

    var body: some View {
        let columns = columns
        let day = model.dayInterval
        let rows = Int((day.duration / 3600).rounded(.up))
        Card(padding: EdgeInsets()) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    PointerReadout(pointer: pointer, hourHeight: hourHeight)
                    Spacer(minLength: 8)
                    IconButton(symbol: "minus.magnifyingglass", label: L("Smaller hours")) { zoom(-1) }
                        .disabled(hourHeight <= Self.heights[0])
                    IconButton(symbol: "plus.magnifyingglass", label: L("Larger hours")) { zoom(1) }
                        .disabled(hourHeight >= Self.heights.last ?? 0)
                }
                .padding(.horizontal, 16)
                .frame(height: 48)
                Hairline()
                GeometryReader { geo in
                    let spans = spans(columns, width: geo.size.width - 10)
                    VStack(spacing: 0) {
                        heads(columns, spans)
                        Hairline()
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(0..<rows, id: \.self) { row in
                                    HourRow(row: row, day: day, hourHeight: hourHeight, gutter: Self.gutter, columns: columns, spans: spans)
                                }
                            }
                            .background(ScrollHandle(scroller: scroller))
                            .overlay(alignment: .topLeading) { lines(width: geo.size.width) }
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let point) = phase { pointer.y = point.y } else { pointer.y = nil }
                            }
                            .gesture(SpatialTapGesture().onEnded { open(at: $0.location, columns, spans) })
                            .simultaneousGesture(MagnifyGesture().onEnded { value in
                                if value.magnification > 1.15 { zoom(1) } else if value.magnification < 0.87 { zoom(-1) }
                            })
                            .popover(item: $opened, attachmentAnchor: .rect(.rect(opened?.rect ?? .zero)), arrowEdge: .trailing) { opened in
                                RecordsInspector(events: opened.events).frame(width: 330).environmentObject(model)
                            }
                            .accessibilityElement()
                            .accessibilityLabel(L("Timeline"))
                            .accessibilityChildren { spoken(columns) }
                        }
                        // A lazy stack keeps old positions when its rows change size,
                        // and clicks would land beside what they point at.
                        .id(hourHeight)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .onAppear { scroller.wanted = (firstHour * hourHeight, false); scroller.go() }
        .onChange(of: model.day) { scroller.wanted = (firstHour * hourHeight, false); scroller.go() }
    }

    // MARK: Contents

    private var columns: [Column] {
        let day = model.dayInterval
        func clip(_ start: Date, _ end: Date) -> (Date, Date) { (max(start, day.start), min(end, day.end)) }
        let several = model.deviceRuns.count > 1
        var columns = model.deviceRuns.map { device, runs in
            var items = runs.map { run in
                Item(start: run.start, end: run.end, color: Palette.color(run.tag), title: run.appName,
                     detail: Fmt.duration(run.end.timeIntervalSince(run.start)), bundleID: run.bundleID,
                     isDimmed: model.tagFilter.map { $0 != (run.tag?.id ?? 0) } ?? false)
            }
            if device.isEmpty {
                items += model.gaps.map {
                    Item(start: $0.start, end: $0.end, color: Theme.faint, title: L("Away"), detail: L("Log"), gap: $0)
                }
            }
            return Column(id: "app" + device, title: several ? model.deviceName(forDevice: device) : L("Apps"),
                          symbol: several ? "laptopcomputer" : "macwindow", weight: several ? 1 : 1.15, look: .strong, items: items)
        }
        let moments = model.dayMoments.filter { $0.kind != .app && model.timelineKind.includes($0) }
        if !moments.isEmpty {
            columns.append(Column(id: "pages", title: L("Pages and files"), symbol: "doc.text", weight: 2.4, look: .soft, items: moments.map { moment in
                let event = moment.main
                return Item(start: moment.start, end: moment.end, color: Palette.color(model.tagger.primary(for: event)),
                            title: moment.title, detail: "\(Fmt.time(moment.start)) – \(Fmt.time(moment.end)) · \(Fmt.exact(moment.seconds))"
                                + (moment.kind == .web ? " · \(event.host ?? "")" : ""),
                            bundleID: event.bundleID, host: moment.kind == .web ? event.host : nil,
                            events: moment.events, isDimmed: !model.passesFilter(event))
            }))
        }
        func background(_ layer: Layer, _ id: String, _ title: String, _ symbol: String, _ weight: CGFloat, _ look: Column.Look) {
            let items = model.background.filter { $0.layer == layer.rawValue && $0.duration >= 5 }.map { event in
                let (start, end) = clip(event.start, event.end)
                return Item(start: start, end: end, color: Palette.color(model.tagger.automatic(for: event).first), title: event.appName,
                            detail: Fmt.duration(end.timeIntervalSince(start)), bundleID: event.bundleID)
            }
            if !items.isEmpty { columns.append(Column(id: id, title: title, symbol: symbol, weight: weight, look: look, items: items)) }
        }
        background(.visible, "visible", L("On screen"), "macwindow.on.rectangle", 0.7, .strip)
        background(.audio, "audio", L("Sound"), "speaker.wave.2.fill", 0.7, .soft)
        background(.mic, "mic", L("Calls"), "phone.fill", 0.7, .soft)
        let planned = model.calendarEntries(in: day).filter { !$0.allDay }
        if !planned.isEmpty {
            columns.append(Column(id: "calendar", title: L("Calendar"), symbol: "calendar", weight: 0.9, look: .soft, items: planned.map {
                let (start, end) = clip($0.start, $0.end)
                return Item(start: start, end: end, color: $0.color.map(Color.init(rgb:)) ?? Theme.muted, title: $0.title,
                            detail: "\(Fmt.time(start)) – \(Fmt.time(end))")
            }))
        }
        for index in columns.indices { arrange(&columns[index]) }
        return columns
    }

    /// Gives items that overlap a place next to each other. On screen, an app
    /// keeps its own strip all day.
    private func arrange(_ column: inout Column) {
        column.items.sort { $0.start < $1.start }
        if column.look == .strip {
            var apps: [String] = []
            for item in column.items { if let id = item.bundleID, !apps.contains(id) { apps.append(id) } }
            for index in column.items.indices {
                column.items[index].lane = apps.firstIndex(of: column.items[index].bundleID ?? "") ?? 0
                column.items[index].lanes = max(1, apps.count)
            }
        } else {
            let places = Lanes.assign(column.items.map { ($0.start, $0.end) })
            for (index, place) in places.enumerated() { (column.items[index].lane, column.items[index].lanes) = place }
        }
    }

    // MARK: Layout

    /// The hour of the first record.
    private var firstHour: CGFloat {
        guard let first = model.events.map(\.start).min() else { return 8 }
        return max(0, (first.timeIntervalSince(model.dayInterval.start) / 3600).rounded(.down))
    }

    private func zoom(_ step: Int) {
        let index = Self.heights.firstIndex { $0 >= hourHeight } ?? 2
        let height = Self.heights[min(max(index + step, 0), Self.heights.count - 1)]
        // The time in the middle stays in the middle.
        scroller.wanted = (scroller.middle * height / hourHeight, true)
        pointer.y = nil
        hourHeight = height
    }

    private func spans(_ columns: [Column], width: CGFloat) -> [ClosedRange<CGFloat>] {
        let total = max(columns.reduce(0) { $0 + $1.weight }, 0.1), usable = max(0, width - Self.gutter)
        var x = Self.gutter
        return columns.map { column in
            let w = usable * column.weight / total
            defer { x += w }
            return (x + 3)...max(x + 3, x + w - 3)
        }
    }

    static func rect(_ item: Item, in span: ClosedRange<CGFloat>, day: DateInterval, hourHeight: Double) -> CGRect {
        let perSecond = hourHeight / 3600
        let each = (span.upperBound - span.lowerBound) / CGFloat(item.lanes)
        return CGRect(x: span.lowerBound + each * CGFloat(item.lane), y: item.start.timeIntervalSince(day.start) * perSecond,
                      width: max(2, each - (item.lanes > 1 ? 2 : 0)),
                      height: max(1.5, item.end.timeIntervalSince(item.start) * perSecond - 1))
    }

    private func heads(_ columns: [Column], _ spans: [ClosedRange<CGFloat>]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(zip(columns, spans)), id: \.0.id) { column, span in
                let width = span.upperBound - span.lowerBound
                HStack(spacing: 6) {
                    Image(systemName: column.symbol).font(.system(size: 11)).foregroundStyle(Theme.muted)
                    if width > 62 { Text(column.title).fontWeight(.semibold).lineLimit(1) }
                }
                .padding(.leading, 4)
                .frame(width: width, height: 34, alignment: .leading)
                .help(column.title)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(column.title)
                .offset(x: span.lowerBound)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .topLeading)
    }

    @ViewBuilder private func lines(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if model.isToday, model.dayInterval.contains(model.latest) {
                let y = model.latest.timeIntervalSince(model.dayInterval.start) * hourHeight / 3600
                Rectangle().fill(Theme.live).frame(width: max(0, width - Self.gutter), height: 1.5).offset(x: Self.gutter, y: y)
            }
            PointerLine(pointer: pointer, hourHeight: hourHeight, gutter: Self.gutter, width: width)
        }
        .allowsHitTesting(false)
    }

    private func open(at point: CGPoint, _ columns: [Column], _ spans: [ClosedRange<CGFloat>]) {
        for (column, span) in zip(columns, spans) where span.contains(point.x) {
            // A little room around the short ones, and the nearest of them.
            let near = column.items.map { ($0, Self.rect($0, in: span, day: model.dayInterval, hourHeight: hourHeight)) }
                .filter { $0.1.insetBy(dx: 0, dy: -3).contains(point) }
                .min { abs($0.1.midY - point.y) - $0.1.height / 2 < abs($1.1.midY - point.y) - $1.1.height / 2 }
            guard let (item, rect) = near else { return }
            if let gap = item.gap { model.offlineDraft = gap; return }
            var events = item.events
            if events.isEmpty, column.look == .strong {
                let device = String(column.id.dropFirst(3))
                events = model.events.filter { $0.device == device && $0.bundleID == item.bundleID && $0.start < item.end && $0.end > item.start }
            }
            if !events.isEmpty { opened = Opened(events: events, rect: rect) }
            return
        }
    }

    private func spoken(_ columns: [Column]) -> some View {
        ForEach(columns) { column in
            ForEach(Array(column.items.enumerated()), id: \.offset) { _, item in
                Rectangle().accessibilityLabel("\(column.title): \(item.title), \(Fmt.time(item.start)) – \(Fmt.time(item.end))")
            }
        }
    }
}

/// Reads and sets how far the board is scrolled.
@MainActor private final class Scroller {
    weak var view: NSView?
    /// Where to go once the view is there: a height, at the top or in the middle.
    var wanted: (y: CGFloat, centred: Bool)?

    var middle: CGFloat { view?.enclosingScrollView.map { $0.contentView.bounds.midY } ?? 0 }

    func go() {
        // After the rows have been laid out.
        DispatchQueue.main.async { [self] in
            guard let wanted, let scroll = view?.enclosingScrollView, let document = scroll.documentView else { return }
            self.wanted = nil
            scroll.layoutSubtreeIfNeeded()
            let clip = scroll.contentView
            let top = wanted.centred ? wanted.y - clip.bounds.height / 2 : wanted.y
            clip.scroll(to: NSPoint(x: 0, y: min(max(0, top), max(0, document.frame.height - clip.bounds.height))))
            scroll.reflectScrolledClipView(clip)
        }
    }
}

private struct ScrollHandle: NSViewRepresentable {
    let scroller: Scroller

    final class Handle: NSView {
        weak var scroller: Scroller?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            scroller?.view = self
            scroller?.go()
        }
    }

    func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        handle.scroller = scroller
        return handle
    }

    func updateNSView(_ view: Handle, context: Context) {}
}

/// One hour of the board. Items that run on are drawn by each hour they
/// touch, so only the hours in view cost anything.
private struct HourRow: View {
    let row: Int
    let day: DateInterval
    let hourHeight: Double
    let gutter: CGFloat
    let columns: [TimelineBoard.Column]
    let spans: [ClosedRange<CGFloat>]

    var body: some View {
        Canvas { context, size in
            let top = Double(row) * hourHeight
            let hour = day.start.addingTimeInterval(Double(row) * 3600)
            var line = Path()
            line.move(to: CGPoint(x: gutter, y: 0.5))
            line.addLine(to: CGPoint(x: size.width, y: 0.5))
            context.stroke(line, with: .color(Theme.fill), lineWidth: 1)
            context.draw(Text(Fmt.time(hour)).font(TypeScale.micro).monospacedDigit().foregroundStyle(Theme.muted),
                         at: CGPoint(x: gutter - 8, y: 3), anchor: .topTrailing)
            context.translateBy(x: 0, y: -top)
            for (column, span) in zip(columns, spans) {
                for item in column.items {
                    let rect = TimelineBoard.rect(item, in: span, day: day, hourHeight: hourHeight)
                    guard rect.maxY > top, rect.minY < top + size.height else { continue }
                    var context = context
                    if item.isDimmed { context.opacity = 0.2 }
                    if column.look == .strip { strip(item, rect, context) } else { block(item, rect, column.look, context) }
                }
            }
        }
        .frame(height: hourHeight)
    }

    private func block(_ item: TimelineBoard.Item, _ rect: CGRect, _ look: TimelineBoard.Column.Look, _ context: GraphicsContext) {
        let shape = Path(roundedRect: rect, cornerRadius: min(6, rect.height / 2), style: .continuous)
        if item.gap != nil {
            context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: min(6, rect.height / 2)), with: .color(Theme.faint),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        } else {
            // A line a few points high needs more colour to be seen.
            context.fill(shape, with: .color(item.color.opacity(rect.height < 6 ? 0.5 : (look == .strong ? 0.26 : 0.13))))
            var edge = context
            edge.clip(to: shape)
            edge.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: 3.5, height: rect.height)), with: .color(item.color))
        }
        guard rect.height >= 12, rect.width >= 24 else { return }
        let tall = rect.height >= 36
        let icon: CGFloat = tall ? 20 : min(14, rect.height - 2)
        var x = rect.minX + 9
        let y = tall ? rect.minY + 7 : rect.midY - icon / 2
        if item.host != nil || item.bundleID != nil, rect.width >= 36 {
            draw(item, in: CGRect(x: x, y: y, width: icon, height: icon), context)
            x += icon + 6
        }
        let width = rect.maxX - x - 5
        guard width > 16 else { return }
        var text = context
        text.clip(to: Path(CGRect(x: x, y: rect.minY, width: width, height: rect.height)))
        func write(_ string: String, _ font: Font, _ color: Color, y: CGFloat, centred: Bool) -> CGFloat {
            let resolved = text.resolve(Text(Self.fit(string, width)).font(font).foregroundStyle(color))
            let size = resolved.measure(in: CGSize(width: 2000, height: 40))
            text.draw(resolved, in: CGRect(x: x, y: centred ? y - size.height / 2 : y, width: size.width + 1, height: size.height))
            return size.height
        }
        if tall {
            let height = write(item.title, .system(size: 12, weight: .semibold), Theme.ink, y: rect.minY + 4, centred: false)
            _ = write(item.detail, .system(size: 11).monospacedDigit(), Theme.muted, y: rect.minY + 4 + height, centred: false)
        } else {
            _ = write(item.title, .system(size: rect.height < 15 ? 10 : 11, weight: .medium), Theme.ink, y: rect.midY, centred: true)
        }
    }

    /// Cuts what cannot fit anyway, so that long titles are not laid out whole.
    private static func fit(_ string: String, _ width: CGFloat) -> String {
        let most = max(4, Int(width / 5))
        return string.count > most ? string.prefix(most) + "…" : string
    }

    private func strip(_ item: TimelineBoard.Item, _ rect: CGRect, _ context: GraphicsContext) {
        context.fill(Path(roundedRect: rect, cornerRadius: min(5, rect.width / 2), style: .continuous), with: .color(item.color.opacity(0.16)))
        let side = min(16, rect.width - 2)
        guard side >= 9 else { return }
        // The icon comes back every two hours, so that it is always in view.
        var y = rect.minY + 3
        while y + side <= rect.maxY {
            draw(item, in: CGRect(x: rect.midX - side / 2, y: y, width: side, height: side), context)
            y += hourHeight * 2
        }
    }

    private func draw(_ item: TimelineBoard.Item, in rect: CGRect, _ context: GraphicsContext) {
        if item.host == nil, let image = item.bundleID.flatMap(AppIcon.installed) {
            context.draw(Image(nsImage: image), in: rect)
            return
        }
        let name = item.host.map(SiteIcon.name) ?? item.title
        let key = item.host.map(SiteIcon.name) ?? item.bundleID ?? item.title
        context.fill(Path(roundedRect: rect, cornerRadius: rect.width * 0.24, style: .continuous), with: .color(LetterTile.color(key)))
        context.draw(Text(LetterTile.letter(name)).font(.system(size: rect.width * 0.56, weight: .bold, design: .rounded)).foregroundStyle(.white),
                     at: CGPoint(x: rect.midX, y: rect.midY))
    }
}

/// The moment under the pointer: a line across all columns.
private struct PointerLine: View {
    @ObservedObject var pointer: TimelineBoard.Pointer
    @EnvironmentObject private var model: AppModel
    let hourHeight: Double
    let gutter: CGFloat
    let width: CGFloat

    var body: some View {
        if let y = pointer.y {
            Rectangle().fill(Theme.ink).frame(width: max(0, width - gutter), height: 1).offset(x: gutter, y: y)
            Text(Fmt.time(model.dayInterval.start.addingTimeInterval(y / hourHeight * 3600)))
                .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.bg)
                .padding(.horizontal, 5).frame(height: 18)
                .background(Theme.ink, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .offset(x: 6, y: y - 9)
        }
    }
}

/// All that was going on at the moment pointed at, or at the end of the day.
private struct PointerReadout: View {
    @ObservedObject var pointer: TimelineBoard.Pointer
    @EnvironmentObject private var model: AppModel
    let hourHeight: Double

    var body: some View {
        if let y = pointer.y {
            Readout(at: model.dayInterval.start.addingTimeInterval(y / hourHeight * 3600))
        } else if let last = model.events.map(\.end).max() {
            Readout(at: last)
        }
    }
}
