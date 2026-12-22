import AppKit
import SwiftUI
import TraceCore

/// What the list on the Timeline page shows.
enum TimelineKind: String, CaseIterable, Identifiable {
    case all, web, files
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("Everything")
        case .web: return L("Web pages")
        case .files: return L("Files")
        }
    }

    func includes(_ moment: Moment) -> Bool {
        switch self {
        case .all: return true
        case .web: return moment.kind == .web
        case .files: return moment.kind == .file
        }
    }
}

/// The day moment by moment: tracks that show what ran side by side, and
/// under them every single stay with its times, how long it took and what
/// else was going on.
struct TimelinePage: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("timelineNewestFirst") private var newestFirst = false

    private var showsBoard: Bool { model.timelineLayout == .hours && !model.searchesAllDays && model.summary.total > 0 }

    var body: some View {
        Page(fills: showsBoard) {
            DayHeader {
                if !model.searchesAllDays {
                    Segmented(options: TimelineLayout.allCases.map { ($0, $0.title) }, selection: $model.timelineLayout)
                }
                if !showsBoard, !model.searchesAllDays {
                    IconButton(symbol: newestFirst ? "arrow.up" : "arrow.down", label: newestFirst ? L("Newest first") : L("Oldest first")) {
                        newestFirst.toggle()
                    }
                }
                SearchField(text: $model.query, placeholder: L("Search this day"), width: 150, wantsFocus: $model.wantsSearch)
            }
        } content: {
            if !model.query.isEmpty {
                Segmented(options: [(false, L("This day")), (true, L("All days"))], selection: $model.searchesAllDays)
            }
            if model.searchesAllDays {
                AllDaysCard()
            } else if model.summary.total == 0 {
                Card { EmptyState(title: L("No activity recorded"), note: "", symbol: "clock").frame(minHeight: 420) }
            } else if showsBoard {
                TypeBar()
                TimelineBoard()
            } else {
                let moments = model.moments.filter(model.timelineKind.includes)
                TracksCard()
                TypeBar()
                if model.timelineKind != .all { PlacesCard(moments: moments) }
                MomentsCard(moments: moments, newestFirst: newestFirst)
            }
        }
        .sheet(isPresented: Binding(get: { model.offlineDraft != nil }, set: { if !$0 { model.offlineDraft = nil } })) {
            if let draft = model.offlineDraft { OfflineForm(stretch: draft).environmentObject(model) }
        }
    }
}

// MARK: Types

/// Everything, or one kind of activity: a click shows when it was done.
private struct TypeBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Fold(below: 760, spacing: 10) {
            FlowLayout(spacing: 6) {
                chip(nil, title: L("Everything"), seconds: model.summary.total, isOn: model.tagFilter == nil) { model.tagFilter = nil }
                ForEach(model.summary.byTag) { total in
                    let isOn = model.tagFilter == total.id
                    chip(total, title: tagName(total.tag), seconds: total.seconds, isOn: isOn) { model.tagFilter = isOn ? nil : total.id }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Segmented(options: TimelineKind.allCases.map { ($0, $0.title) }, selection: Binding(
                get: { model.timelineKind },
                set: { model.timelineKind = $0; model.activityFilter = nil }))
        }
    }

    private func chip(_ total: TagTotal?, title: String, seconds: TimeInterval, isOn: Bool, action: @escaping () -> Void) -> some View {
        let color = total.map { Palette.color($0.tag) } ?? Theme.accent
        return Button(action: action) {
            HStack(spacing: 7) {
                if let total { Swatch(total.tag, size: 9, round: true) }
                Text(title).fontWeight(isOn ? .semibold : .medium).lineLimit(1)
                Text(Fmt.duration(seconds)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(isOn ? color.opacity(0.16) : Theme.fill, in: Capsule())
            .overlay(Capsule(style: .circular).strokeBorder(isOn ? color : .clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: Tracks

/// What was in front on each Mac, what played, the calls and the calendar,
/// one above the other. Pointing at a moment tells all that was going on.
private struct TracksCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var pointed: Date?
    @State private var drag: ClosedRange<CGFloat>?

    private struct Track: Identifiable {
        struct Bar { let start: Date, end: Date, color: Color, label: String, bundleID: String?, tag: Int64? }
        let id: String
        let title: String
        let symbol: String
        let height: CGFloat
        let bars: [Bar]
    }

    private var tracks: [Track] {
        let day = model.dayInterval
        func clipped(_ start: Date, _ end: Date) -> (Date, Date) { (max(start, day.start), min(end, day.end)) }
        var tracks = model.deviceRuns.map { device, runs in
            Track(id: "front-" + device, title: model.deviceRuns.count > 1 ? model.deviceName(forDevice: device) : L("In front"),
                  symbol: model.deviceRuns.count > 1 ? "laptopcomputer" : "macwindow", height: 38,
                  bars: runs.map { .init(start: $0.start, end: $0.end, color: Palette.color($0.tag), label: $0.appName,
                                         bundleID: $0.bundleID, tag: $0.tag?.id ?? 0) })
        }
        for (layer, title, symbol) in [(Layer.audio, L("Sound"), "speaker.wave.2.fill"), (.mic, L("Calls"), "phone.fill")] {
            let events = model.background.filter { $0.layer == layer.rawValue && $0.duration >= 5 }
            guard !events.isEmpty else { continue }
            tracks.append(Track(id: title, title: title, symbol: symbol, height: 20, bars: events.map {
                let (start, end) = clipped($0.start, $0.end)
                return .init(start: start, end: end, color: Palette.color(model.tagger.automatic(for: $0).first).opacity(0.35),
                             label: $0.appName, bundleID: $0.bundleID, tag: nil)
            }))
        }
        let planned = model.calendarEntries(in: model.dayInterval).filter { !$0.allDay }
        if !planned.isEmpty {
            tracks.append(Track(id: "calendar", title: L("Calendar"), symbol: "calendar", height: 20, bars: planned.map {
                let (start, end) = clipped($0.start, $0.end)
                return .init(start: start, end: end, color: ($0.color.map(Color.init(rgb:)) ?? Theme.muted).opacity(0.3),
                             label: $0.title, bundleID: nil, tag: nil)
            }))
        }
        return tracks
    }

    var body: some View {
        let tracks = tracks
        let bars = tracks.flatMap(\.bars)
        let scale = DayScale(day: model.day, first: bars.map(\.start).min(), last: bars.map(\.end).max())
        // As wide as the longest name, which differs a lot between languages.
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let labels = min(150, 34 + (tracks.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 50))
        Card(padding: EdgeInsets(top: 16, leading: 20, bottom: 14, trailing: 22)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    if let pointed { Readout(at: pointed) } else { heading }
                    Spacer(minLength: 0)
                    if let selection = model.selection {
                        Button { model.selection = nil } label: {
                            HStack(spacing: 6) {
                                Text("\(Fmt.time(selection.start)) – \(Fmt.time(selection.end))").monospacedDigit()
                                Image(systemName: "xmark.circle.fill")
                            }
                            .foregroundStyle(Theme.accent).padding(.horizontal, 10).frame(height: 28)
                            .background(Theme.soft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(L("Whole day"))
                        .accessibilityLabel(L("Whole day"))
                    }
                }
                .frame(height: 30)
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(tracks) { track in
                            HStack(spacing: 7) {
                                Image(systemName: track.symbol).font(.system(size: 11)).foregroundStyle(Theme.muted).frame(width: 16)
                                Text(track.title).font(TypeScale.caption).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
                            }
                            .frame(height: track.height)
                        }
                    }
                    .frame(width: labels, alignment: .leading)
                    VStack(spacing: 6) {
                        lanes(tracks, scale: scale)
                        hours(scale)
                    }
                }
            }
        }
    }

    private var heading: some View {
        Text(L("Side by side")).font(TypeScale.heading)
            .help(L("Point at a moment to see everything that was going on. Click to list it, drag to pick a period."))
    }

    private func lanes(_ tracks: [Track], scale: DayScale) -> some View {
        let total = tracks.reduce(0) { $0 + $1.height } + CGFloat(max(0, tracks.count - 1)) * 6
        return GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    var y: CGFloat = 0
                    for track in tracks {
                        context.fill(Path(roundedRect: CGRect(x: 0, y: y, width: size.width, height: track.height), cornerRadius: 6), with: .color(Theme.fill))
                        for bar in track.bars { draw(bar, y: y, height: track.height, width: size.width, scale: scale, context) }
                        y += track.height + 6
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase { pointed = moment(point.x, width, scale) } else { pointed = nil }
                }
                .gesture(SpatialTapGesture().onEnded { tap in pick(moment(tap.location.x, width, scale), y: tap.location.y, tracks) })
                marks(scale, width: width, height: total + 6)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { value in
                    let a = min(max(0, value.startLocation.x), width), b = min(max(0, value.location.x), width)
                    drag = min(a, b)...max(a, b)
                }
                .onEnded { _ in
                    if let drag { model.selection = DateInterval(start: moment(drag.lowerBound, width, scale), end: moment(drag.upperBound, width, scale)) }
                    drag = nil
                })
        }
        .frame(height: total)
        .accessibilityElement()
        .accessibilityLabel(L("Side by side"))
        .accessibilityValue(tracks.map { track in
            "\(track.title): " + track.bars.prefix(40).map { "\($0.label) \(Fmt.time($0.start)) – \(Fmt.time($0.end))" }.joined(separator: ", ")
        }.joined(separator: ". "))
    }

    /// The part picked, and the moment pointed at or now.
    private func marks(_ scale: DayScale, width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if let band = band(scale, width: width) {
                RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2)
                    .frame(width: max(6, band.upperBound - band.lowerBound), height: height)
                    .offset(x: band.lowerBound, y: -3)
            }
            if let pointed, drag == nil {
                Rectangle().fill(Theme.ink).frame(width: 1.5, height: height).offset(x: width * scale.fraction(pointed), y: -3)
            } else if model.isToday, scale.fraction(model.latest) <= 1 {
                Rectangle().fill(Theme.live).frame(width: 1.5, height: height).offset(x: width * scale.fraction(model.latest), y: -3)
            }
        }
        .allowsHitTesting(false)
    }

    private func draw(_ bar: Track.Bar, y: CGFloat, height: CGFloat, width: CGFloat, scale: DayScale, _ context: GraphicsContext) {
        let x = width * scale.fraction(bar.start), w = max(1.5, width * scale.length(bar.end.timeIntervalSince(bar.start)) - 1)
        let rect = CGRect(x: x, y: y, width: w, height: height)
        var context = context
        // A filter leaves only its own kind in colour.
        if let filter = model.tagFilter, let tag = bar.tag, tag != filter { context.opacity = 0.18 }
        context.fill(Path(roundedRect: rect, cornerRadius: min(4, w / 2), style: .continuous), with: .color(bar.color))
        guard w >= 26 else { return }
        if height > 30 {
            if let icon = bar.bundleID.flatMap(AppIcon.installed) {
                context.draw(Image(nsImage: icon), in: CGRect(x: rect.midX - 11, y: rect.midY - 11, width: 22, height: 22))
            } else {
                context.draw(Text(bar.label.prefix(1).uppercased()).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white),
                             at: CGPoint(x: rect.midX, y: rect.midY))
            }
        } else if height <= 30, w >= 44 {
            let text = context.resolve(Text(bar.label).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.ink))
            var clipped = context
            clipped.clip(to: Path(rect.insetBy(dx: 5, dy: 0)))
            let size = text.measure(in: CGSize(width: 600, height: height))
            clipped.draw(text, in: CGRect(x: rect.minX + 6, y: rect.midY - size.height / 2, width: size.width + 1, height: size.height))
        }
    }

    private func hours(_ scale: DayScale) -> some View {
        GeometryReader { geo in
            let count = max(1, scale.hours.count - 1)
            let step = geo.size.width / CGFloat(count) < 34 ? 2 : 1
            ForEach(scale.labels(step: step), id: \.self) { hour in
                Text(String(format: "%02d", hour)).font(TypeScale.micro).foregroundStyle(Theme.muted).fixedSize()
                    .position(x: min(max(geo.size.width * CGFloat(hour - scale.hours.lowerBound) / CGFloat(count), 8), geo.size.width - 8), y: 7)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private func band(_ scale: DayScale, width: CGFloat) -> ClosedRange<CGFloat>? {
        if let drag { return drag }
        guard let selection = model.selection else { return nil }
        let a = max(0, width * scale.fraction(selection.start)), b = min(width, width * scale.fraction(selection.end))
        return b > a ? a...b : nil
    }

    private func moment(_ x: CGFloat, _ width: CGFloat, _ scale: DayScale) -> Date { scale.date(at: min(max(0, x / max(width, 1)), 1)) }

    /// Picks the bar that was clicked; one more click lets go of it.
    private func pick(_ moment: Date, y: CGFloat, _ tracks: [Track]) {
        var top: CGFloat = 0
        for track in tracks {
            defer { top += track.height + 6 }
            guard y >= top, y <= top + track.height else { continue }
            guard let bar = track.bars.last(where: { $0.start <= moment && $0.end >= moment }) else { break }
            let span = DateInterval(start: bar.start, end: bar.end)
            model.selection = model.selection == span ? nil : span
            return
        }
        model.selection = nil
    }
}

/// Everything that was going on at one moment, in a line.
struct Readout: View {
    @EnvironmentObject private var model: AppModel
    let at: Date

    var body: some View {
        let front = model.events.filter { $0.start <= at && $0.end >= at }
        let other = model.background.filter { $0.start <= at && $0.end >= at && $0.layer != Layer.open.rawValue }
        HStack(spacing: 10) {
            Text(Fmt.time(at)).font(TypeScale.figure)
            if front.isEmpty { Text(L("Away")).foregroundStyle(Theme.muted) }
            ForEach(front.prefix(2), id: \.id) { event in
                HStack(spacing: 7) {
                    AppIcon(bundleID: event.bundleID, size: 20)
                    Text(event.headline).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if model.deviceRuns.count > 1 { Badge(text: model.deviceName(for: event)) }
                }
            }
            let items = Self.alongside(other, except: front.map(\.bundleID))
            if !items.isEmpty { AlongsideRow(items: items) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    static func alongside(_ events: [ActivityEvent], except front: [String]) -> [Moment.Alongside] {
        [Layer.mic, .audio, .visible].flatMap { layer in
            var seen: Set<String> = []
            return events.filter { $0.layer == layer.rawValue && seen.insert($0.bundleID).inserted && !(layer == .visible && front.contains($0.bundleID)) }
                .map { Moment.Alongside(bundleID: $0.bundleID, appName: $0.appName, layer: layer) }
        }
    }
}

/// What ran at the same time: calls and sound by name, windows as icons.
struct AlongsideRow: View {
    let items: [Moment.Alongside]

    var body: some View {
        let heard = items.filter { $0.layer != .visible }, windows = items.filter { $0.layer == .visible }
        HStack(spacing: 6) {
            ForEach(heard.prefix(2), id: \.self) { item in
                HStack(spacing: 4) {
                    Image(systemName: item.layer == .mic ? "phone.fill" : "speaker.wave.2.fill").font(.system(size: 9)).foregroundStyle(Theme.muted)
                    AppIcon(bundleID: item.bundleID, size: 15)
                    Text(item.appName).font(.system(size: 11)).lineLimit(1)
                }
                .padding(.horizontal, 7).frame(height: 22)
                .background(Theme.fill, in: Capsule())
                .help(String(format: item.layer == .mic ? L("On a call in %@") : L("%@ was playing"), item.appName))
            }
            if !windows.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "macwindow.on.rectangle").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    ForEach(windows.prefix(3), id: \.self) { AppIcon(bundleID: $0.bundleID, size: 15) }
                    if windows.count > 3 { Text("+\(windows.count - 3)").font(.system(size: 11)).foregroundStyle(Theme.muted) }
                }
                .padding(.horizontal, 7).frame(height: 22)
                .background(Theme.fill, in: Capsule())
                .help(String(format: L("Also on screen: %@"), windows.map(\.appName).joined(separator: L(", "))))
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(items.map(\.appName).joined(separator: ", "))
    }
}

extension Moment {
    /// The page, file or window, or the app when nothing more is known.
    var title: String {
        let event = main
        switch kind {
        case .web: return event.title.isEmpty ? (event.host ?? "") : event.title
        case .file: return ((event.path ?? "") as NSString).lastPathComponent
        case .window: return event.title
        case .offline: return event.title.isEmpty ? event.appName : event.title
        case .app: return event.appName
        }
    }
}

// MARK: Sites and files

/// The sites or files of the day, with visits and time. A click lists only
/// what happened there.
private struct PlacesCard: View {
    @EnvironmentObject private var model: AppModel
    let moments: [Moment]
    @State private var showsAll = false

    var body: some View {
        let isWeb = model.timelineKind == .web
        let places = isWeb ? Analyzer.sites(moments) : Analyzer.files(moments)
        let limit = 8
        if !places.isEmpty {
            Card(padding: EdgeInsets(top: 16, leading: 14, bottom: 12, trailing: 14)) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(isWeb ? L("Sites") : L("Files")).font(TypeScale.heading)
                        Text("\(places.count)").foregroundStyle(Theme.muted)
                        Spacer()
                        if places.count > limit {
                            Button(showsAll ? L("Show fewer") : L("Show all")) { showsAll.toggle() }.buttonStyle(.trLink)
                        }
                    }
                    .padding(.horizontal, 8)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 12)], spacing: 0) {
                        ForEach(showsAll ? places : Array(places.prefix(limit))) { place in row(place, isWeb: isWeb) }
                    }
                }
            }
        }
    }

    private func row(_ place: PlaceTotal, isWeb: Bool) -> some View {
        let filter: ActivityFilter = isWeb ? .site(place.label) : .file(place.label)
        let isOn = model.activityFilter == filter
        return Button { model.activityFilter = isOn ? nil : filter } label: {
            HStack(spacing: 10) {
                if isWeb { SiteIcon(host: place.label, size: 22) } else { FileIcon(path: place.label, size: 22) }
                Text(isWeb ? place.label : (place.label as NSString).lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                Text(Fmt.visits(place.visits)).foregroundStyle(Theme.muted).fixedSize()
                Text(Fmt.exact(place.seconds)).fontWeight(.semibold).monospacedDigit().frame(minWidth: 62, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(isOn ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(RowFeedback())
        .help(isWeb ? place.label : Analyzer.abbreviate(place.label))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: List

private struct MomentsCard: View {
    @EnvironmentObject private var model: AppModel
    let moments: [Moment]
    let newestFirst: Bool

    private enum Line: Identifiable {
        case hour(Date), moment(Moment), away(DateInterval)
        var id: String {
            switch self {
            case .hour(let date): return "h\(date.timeIntervalSince1970)"
            case .moment(let moment): return moment.id
            case .away(let gap): return "a\(gap.start.timeIntervalSince1970)"
            }
        }
    }

    private var isFiltered: Bool {
        model.timelineKind != .all || model.tagFilter != nil || model.activityFilter != nil || !model.query.isEmpty
    }

    private var lines: [Line] {
        let scope = model.scope
        let gaps = isFiltered ? [] : model.gaps.filter { $0.start >= scope.start && $0.end <= scope.end }
        var all: [(Date, Line)] = moments.map { ($0.start, .moment($0)) } + gaps.map { ($0.start, .away($0)) }
        all.sort { newestFirst ? $0.0 > $1.0 : $0.0 < $1.0 }
        var lines: [Line] = []
        var hour: Date?
        for (start, line) in all {
            let own = Calendar.current.dateInterval(of: .hour, for: start)?.start ?? start
            if own != hour { lines.append(.hour(own)) }
            hour = own
            lines.append(line)
        }
        return lines
    }

    var body: some View {
        let seconds = moments.reduce(0) { $0 + $1.seconds }
        Card(padding: EdgeInsets(top: 16, leading: 14, bottom: 14, trailing: 14)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).font(TypeScale.heading).lineLimit(1)
                    // The whole day's time is on the chip above already.
                    if isFiltered || model.selection != nil { Text(Fmt.duration(seconds)).font(TypeScale.figure) }
                    if let filter = model.activityFilter {
                        Button { model.activityFilter = nil } label: {
                            HStack(spacing: 6) {
                                Text(filter.shortTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
                                Image(systemName: "xmark.circle.fill")
                            }
                            .foregroundStyle(Theme.accent).padding(.horizontal, 10).frame(height: 26).background(Theme.soft, in: Capsule())
                        }
                        .buttonStyle(.plain).fixedSize().help(L("Clear"))
                    }
                    Spacer()
                    Text(model.timelineKind == .web ? Fmt.visits(moments.count) : Fmt.stretches(moments.count)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 8)
                if moments.isEmpty {
                    EmptyState(title: model.timelineKind == .web ? L("No web pages recorded") : L("No matching records"), note: "", symbol: "clock").frame(minHeight: 200)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        switch line {
                        case .hour(let date): hour(date)
                        case .moment(let moment): MomentRow(moment: moment)
                        case .away(let gap): AwayLine(gap: gap)
                        }
                    }
                }
            }
        }
    }

    private var title: String {
        if let id = model.tagFilter { return tagName(model.tags.first { $0.id == id }) }
        return model.timelineKind == .all ? L("Moment by moment") : model.timelineKind.title
    }

    private func hour(_ date: Date) -> some View {
        HStack(spacing: 10) {
            Text(Fmt.time(date)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.muted)
            Hairline()
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One stay: from when to when, where, what else ran, and for how long.
private struct MomentRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.pageWidth) private var pageWidth
    let moment: Moment
    @State private var hovering = false
    @State private var isOpen = false

    var body: some View {
        let event = moment.main
        let tag = model.tagger.primary(for: event)
        HStack(spacing: 12) {
            Text("\(Fmt.time(moment.start)) – \(Fmt.time(moment.end))").monospacedDigit().foregroundStyle(Theme.ink).fixedSize()
                .frame(width: 98, alignment: .leading)
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Palette.color(tag)).frame(width: 4).padding(.vertical, 5)
            icon(event)
            VStack(alignment: .leading, spacing: 2) {
                Text(moment.title).fontWeight(.medium).lineLimit(1)
                if let place = place(event) {
                    Text(place).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if hovering, let link { IconButton(symbol: link.symbol, label: link.label, action: link.open) }
            if model.deviceRuns.count > 1, pageWidth > 700 { Badge(text: model.deviceName(forDevice: moment.device)) }
            if pageWidth > 760, !moment.alongside.isEmpty { AlongsideRow(items: moment.alongside) }
            if pageWidth > 620 {
                Menu {
                    ForEach(model.tags.filter(\.enabled)) { tag in Button(tag.displayName) { model.retag(moment.events, as: tag) } }
                    if moment.events.contains(where: model.hasManualTag) {
                        Divider()
                        Button(L("Back to automatic tags")) { model.clearTags(of: moment.events) }
                    }
                } label: { TagChip(tag: tag, round: true) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help(L("Change tag"))
            }
            Text(Fmt.exact(moment.seconds)).fontWeight(.semibold).monospacedDigit().frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 48)
        .background(isOpen ? Theme.soft : (hovering ? Theme.hover : .clear), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { isOpen = true }
        .onHover { hovering = $0 }
        .popover(isPresented: $isOpen, arrowEdge: .trailing) {
            RecordsInspector(events: moment.events.count > 1 ? moment.events : [event]).frame(width: 330).environmentObject(model)
        }
        .contextMenu {
            if let link { Button(link.label, action: link.open) }
            if let url = event.url { Button(L("Copy address")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url, forType: .string) } }
            Button(L("Show in Records")) { if let id = event.id { model.showRecord(id, on: event.start) } }
            if !event.isOffline { Button(L("Make a rule…")) { model.ruleDraft = model.draft(for: event, tag: tag) } }
            if moment.events.contains(where: model.canEdit) {
                Divider()
                Button(L("Delete this record"), role: .destructive) { model.delete(moment.events) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isOpen = true }
    }

    @ViewBuilder private func icon(_ event: ActivityEvent) -> some View {
        if moment.kind == .web, let host = event.host {
            SiteIcon(host: host, size: 28)
                .overlay(alignment: .bottomTrailing) { AppIcon(bundleID: event.bundleID, size: 15).offset(x: 5, y: 4) }
                .help("\(host) · \(event.appName)")
        } else {
            AppIcon(bundleID: event.bundleID, size: 28).help(event.appName)
        }
    }

    private func place(_ event: ActivityEvent) -> String? {
        switch moment.kind {
        case .web: return event.detail
        case .file: return [event.appName, event.detail].compactMap { $0 }.joined(separator: " · ")
        case .window: return event.appName
        case .offline: return L("Logged by hand")
        case .app: return nil
        }
    }

    /// Goes back to the page or the file.
    private var link: (symbol: String, label: String, open: () -> Void)? {
        let event = moment.main
        if moment.kind == .web, let url = event.url.flatMap(URL.init(string:)), url.scheme?.hasPrefix("http") == true {
            return ("arrow.up.right.square", L("Open this page"), { NSWorkspace.shared.open(url) })
        }
        if moment.kind == .file, event.isLocal, let path = event.path {
            return ("folder", L("Show in Finder"), { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) })
        }
        return nil
    }
}

/// Time nothing was recorded.
private struct AwayLine: View {
    @EnvironmentObject private var model: AppModel
    let gap: DateInterval

    var body: some View {
        HStack(spacing: 12) {
            Text("\(Fmt.time(gap.start)) – \(Fmt.time(gap.end))").monospacedDigit().foregroundStyle(Theme.muted).fixedSize()
                .frame(width: 98, alignment: .leading)
            Capsule().strokeBorder(Theme.faint, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 4).padding(.vertical, 5)
            Image(systemName: "figure.walk").font(.system(size: 14)).foregroundStyle(Theme.muted).frame(width: 28)
            Text(L("Away")).foregroundStyle(Theme.muted)
            Button(L("Log")) { model.offlineDraft = gap }.buttonStyle(.trLink).help(L("Write down what you did in this time"))
            Spacer(minLength: 8)
            Text(Fmt.exact(gap.duration)).foregroundStyle(Theme.muted).monospacedDigit().frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
    }
}

// MARK: All days

/// Where the search text turns up on any day: when a page was last visited,
/// how often, and for how long.
private struct AllDaysCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var found: [(day: Date, moments: [Moment])]?

    private struct Key: Equatable { let query: String, tag: Int64?, kind: TimelineKind, device: String? }

    var body: some View {
        let moments = (found ?? []).flatMap(\.moments)
        Card(padding: EdgeInsets(top: 16, leading: 14, bottom: 14, trailing: 14)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(model.query).font(TypeScale.heading).lineLimit(1)
                    Text(Fmt.duration(moments.reduce(0) { $0 + $1.seconds })).font(TypeScale.figure)
                    if found == nil { ProgressView().controlSize(.small) }
                    Spacer()
                    Text(Fmt.stretches(moments.count)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 8)
                if found != nil, moments.isEmpty {
                    EmptyState(title: L("No matching records"), note: "", symbol: "magnifyingglass").frame(minHeight: 260)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(found ?? [], id: \.day) { day, moments in
                        Button {
                            model.searchesAllDays = false
                            model.day = day
                        } label: {
                            HStack(spacing: 10) {
                                Text(Fmt.dayTitle(day)).fontWeight(.semibold)
                                Text(Fmt.duration(moments.reduce(0) { $0 + $1.seconds })).foregroundStyle(Theme.muted)
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.muted)
                                Hairline()
                            }
                            .padding(.horizontal, 8).frame(height: 38).contentShape(Rectangle())
                        }
                        .buttonStyle(RowFeedback())
                        .help(L("Open this day"))
                        ForEach(moments.reversed()) { MomentRow(moment: $0) }
                    }
                }
            }
        }
        .task(id: Key(query: model.query, tag: model.tagFilter, kind: model.timelineKind, device: model.deviceFilter)) {
            // Wait until the typing pauses.
            try? await Task.sleep(for: .seconds(0.2))
            guard !Task.isCancelled else { return }
            let result = await model.searchAllDays()
            if !Task.isCancelled { found = result }
        }
    }
}

// MARK: One type on the Day page

/// When the tag picked was done: each stretch with its times. The answer to
/// "when did I study today".
struct TagTimesCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let id = model.tagFilter {
            let tag = model.tags.first { $0.id == id }
            let blocks = model.scopedBlocks
            let seconds = blocks.flatMap(\.events).reduce(0) { $0 + $1.duration }
            Card(padding: EdgeInsets(top: 16, leading: 12, bottom: 12, trailing: 12)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Swatch(tag, size: 12, round: true)
                        Text(tagName(tag)).font(TypeScale.heading)
                        Text(Fmt.duration(seconds)).font(TypeScale.figure)
                        Text(Fmt.stretches(blocks.count)).foregroundStyle(Theme.muted)
                        Spacer()
                        Button(L("Open the timeline")) { model.pane = .timeline }.buttonStyle(.trLink)
                        Button(L("Show all tags")) { model.tagFilter = nil }.buttonStyle(.trBordered)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                    ForEach(blocks) { block in row(block) }
                }
            }
        }
    }

    private func row(_ block: Block) -> some View {
        let span = DateInterval(start: block.start, end: block.end)
        return Button {
            model.selection = model.selection == span ? nil : span
        } label: {
            HStack(spacing: 12) {
                Text("\(Fmt.time(block.start)) – \(Fmt.time(block.end))").monospacedDigit().fontWeight(.medium).fixedSize().frame(width: 98, alignment: .leading)
                RoundedRectangle(cornerRadius: 2).fill(Palette.color(block.tag)).frame(width: 4, height: 22)
                HStack(spacing: -5) {
                    ForEach(Array(NSOrderedSet(array: block.events.map(\.bundleID)).array as? [String] ?? []).prefix(4), id: \.self) { AppIcon(bundleID: $0, size: 22) }
                }
                Text(block.title).lineLimit(1).truncationMode(.middle)
                if model.deviceRuns.count > 1 { Badge(text: model.deviceName(forDevice: block.device)) }
                Spacer(minLength: 8)
                Text(Fmt.exact(block.events.reduce(0) { $0 + $1.duration })).fontWeight(.semibold).monospacedDigit()
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .background(model.selection == span ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(RowFeedback())
        .help(L("Look at this part of the day"))
    }
}

// MARK: Macs

/// The Macs whose records are shown: all of them, or one.
struct DeviceTabs: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        FlowLayout(spacing: 6) {
            tab(L("All Macs"), symbol: "square.stack.3d.up", device: nil, seconds: model.deviceTotals.values.reduce(0, +))
            tab(model.deviceName, symbol: "laptopcomputer", device: "", seconds: model.deviceTotals[""] ?? 0)
            ForEach(model.devices) { device in
                tab(device.displayName, symbol: "desktopcomputer", device: device.id, seconds: model.deviceTotals[device.id] ?? 0)
            }
            if model.deviceFilter == nil, model.showsDay, model.macOverlap >= 60 {
                Text(String(format: L("%@ on two Macs at once"), Fmt.duration(model.macOverlap)))
                    .font(TypeScale.caption).foregroundStyle(Theme.muted).frame(height: 32).padding(.leading, 6)
                    .help(L("Time on two Macs at once counts for each of them."))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Show records from"))
    }

    private func tab(_ name: String, symbol: String, device: String?, seconds: TimeInterval) -> some View {
        let isOn = model.deviceFilter == device
        return Button { model.deviceFilter = device } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(isOn ? Theme.accent : Theme.muted)
                Text(name).fontWeight(isOn ? .semibold : .medium).lineLimit(1)
                if model.showsDay, seconds >= 1 { Text(Fmt.duration(seconds)).foregroundStyle(Theme.muted) }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(isOn ? Theme.soft : Theme.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
