import Foundation

/// One stay in the same place: a page, a file, a window or an app. What the
/// Timeline page lists, one line each.
public struct Moment: Identifiable, Sendable {
    /// Something that ran or was on screen at the same time.
    public struct Alongside: Hashable, Sendable {
        public let bundleID: String
        public let appName: String
        public let layer: Layer

        public init(bundleID: String, appName: String, layer: Layer) {
            self.bundleID = bundleID
            self.appName = appName
            self.layer = layer
        }
    }

    public enum Kind: Sendable { case web, file, window, app, offline }

    public private(set) var events: [ActivityEvent]
    public let start: Date
    public private(set) var end: Date
    /// Time actually recorded; short gaps between its records are not in it.
    public private(set) var seconds: TimeInterval
    public internal(set) var alongside: [Alongside] = []

    public var id: String { "\(events[0].device)-\(events[0].id ?? 0)-\(start.timeIntervalSince1970)" }
    public var device: String { events[0].device }
    public var bundleID: String { events[0].bundleID }
    public var appName: String { events[0].appName }

    /// The record that says most about the stay: the longest with a title.
    public var main: ActivityEvent {
        events.filter { !$0.title.isEmpty }.max { $0.duration < $1.duration } ?? events[0]
    }

    public var kind: Kind {
        let event = main
        if event.isOffline { return .offline }
        if !(event.path ?? "").isEmpty { return .file }
        if event.host != nil { return .web }
        return event.title.isEmpty || event.title == event.appName ? .app : .window
    }

    init(_ event: ActivityEvent, span: DateInterval) {
        events = [event]
        start = span.start
        end = span.end
        seconds = span.duration
    }

    mutating func add(_ event: ActivityEvent, span: DateInterval) {
        events.append(event)
        end = max(end, span.end)
        seconds += span.duration
    }

    /// Whether `event` is still the same page, file or window.
    func continues(with event: ActivityEvent) -> Bool {
        guard let last = events.last, last.bundleID == event.bundleID else { return false }
        if let path = event.path, !path.isEmpty { return last.path == path }
        guard (last.path ?? "").isEmpty else { return false }
        let titles = (Self.plain(last.title), Self.plain(event.title))
        let sameTitle = titles.0 == titles.1 || titles.0.isEmpty || titles.1.isEmpty
        if let url = event.url, !url.isEmpty, let known = last.url, !known.isEmpty { return known == url && sameTitle }
        return titles.0 == titles.1
    }

    /// A title without the count of unread things some sites put before it:
    /// "(3) Inbox" and "(4) Inbox" are the same page.
    static func plain(_ title: String) -> String {
        guard title.hasPrefix("("), let close = title.firstIndex(of: ")"),
              title[title.index(after: title.startIndex)..<close].allSatisfy({ $0.isNumber || $0 == "+" }) else { return title }
        return title[title.index(after: close)...].trimmingCharacters(in: .whitespaces)
    }
}

/// Everything done on one site, or in one file, during a day.
public struct PlaceTotal: Identifiable, Sendable {
    public let label: String
    public let visits: Int
    public let seconds: TimeInterval
    public var id: String { label }
}

extension Analyzer {
    /// The day as stays, oldest first. Records of the same page or window that
    /// follow each other within `gap` seconds are one stay. `background` is
    /// what played, was on a call or on screen; each stay says what of it ran
    /// at the same time on the same Mac.
    public static func moments(_ events: [ActivityEvent], background: [ActivityEvent] = [],
                               in day: DateInterval, gap: TimeInterval = 10) -> [Moment] {
        let others = Dictionary(grouping: background.filter { $0.layer != Layer.open.rawValue && $0.layer > 0 }, by: \.device)
        return Dictionary(grouping: events, by: \.device).flatMap { device, own -> [Moment] in
            var moments: [Moment] = []
            for event in own {
                guard let span = clip(event, to: day) else { continue }
                if let last = moments.last, span.start.timeIntervalSince(last.end) <= gap, last.continues(with: event) {
                    moments[moments.count - 1].add(event, span: span)
                } else {
                    moments.append(Moment(event, span: span))
                }
            }
            addAlongside(others[device] ?? [], to: &moments)
            return moments
        }
        .sorted { $0.start < $1.start }
    }

    private static func addAlongside(_ background: [ActivityEvent], to moments: inout [Moment]) {
        let waiting = background.sorted { $0.start < $1.start }
        var next = 0
        var running: [ActivityEvent] = []
        for index in moments.indices {
            let moment = moments[index]
            while next < waiting.count, waiting[next].start < moment.end {
                running.append(waiting[next])
                next += 1
            }
            running.removeAll { $0.end <= moment.start }
            // Something that only just began or ended says little about the stay.
            let least = min(5, moment.end.timeIntervalSince(moment.start) / 2)
            var found: Set<Moment.Alongside> = []
            for event in running {
                guard let layer = Layer(rawValue: event.layer),
                      !(layer == .visible && event.bundleID == moment.bundleID),
                      min(event.end, moment.end).timeIntervalSince(max(event.start, moment.start)) >= least else { continue }
                found.insert(Moment.Alongside(bundleID: event.bundleID, appName: event.appName, layer: layer))
            }
            // Calls first, then sound, then windows.
            func order(_ layer: Layer) -> Int { layer == .mic ? 0 : (layer == .audio ? 1 : 2) }
            moments[index].alongside = found.sorted { (order($0.layer), $0.appName) < (order($1.layer), $1.appName) }
        }
    }

    /// Sites with the number of visits and the time on each, longest first.
    public static func sites(_ moments: [Moment]) -> [PlaceTotal] {
        places(moments.filter { $0.kind == .web }) { $0.main.host ?? "" }
    }

    /// Files with how often each was in front and for how long.
    public static func files(_ moments: [Moment]) -> [PlaceTotal] {
        places(moments.filter { $0.kind == .file }) { $0.main.path ?? "" }
    }

    private static func places(_ moments: [Moment], _ label: (Moment) -> String) -> [PlaceTotal] {
        Dictionary(grouping: moments, by: label).map { key, group in
            PlaceTotal(label: key, visits: group.count, seconds: group.reduce(0) { $0 + $1.seconds })
        }
        .sorted { ($1.seconds, $0.label) < ($0.seconds, $1.label) }
    }

    /// Time two or more Macs were in use at once, which totals over all Macs
    /// contain once for each of them.
    public static func overlap(_ events: [ActivityEvent], in day: DateInterval) -> TimeInterval {
        let spans = events.compactMap { clip($0, to: day) }.sorted { $0.start < $1.start }
        var covered: TimeInterval = 0
        var reach = Date.distantPast
        for span in spans where span.end > reach {
            covered += span.end.timeIntervalSince(max(span.start, reach))
            reach = span.end
        }
        return max(0, spans.reduce(0) { $0 + $1.duration } - covered)
    }
}
