import XCTest
@testable import TraceCore

final class MomentTests: XCTestCase {
    private let t0 = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_790_000_000)).addingTimeInterval(9 * 3600)
    private var day: DateInterval { DateInterval(start: Calendar.current.startOfDay(for: t0), duration: 86_400) }

    private func event(_ from: Double, _ to: Double, _ bundle: String = "com.apple.Safari", title: String = "", path: String? = nil,
                       url: String? = nil, layer: Layer = .front, device: String = "") -> ActivityEvent {
        var event = ActivityEvent(sample: Sample(bundleID: bundle, appName: bundle, title: title, path: path, url: url),
                                  start: t0 + from, end: t0 + to)
        event.layer = layer.rawValue
        event.device = device
        return event
    }

    func testNoTimeIsLostBetweenTwoThings() throws {
        let store = try EventStore()
        // A different page at every sample, two seconds apart.
        for step in 0...300 {
            try store.heartbeat(Sample(bundleID: "a", appName: "A", title: "Page \(step / 3)"), at: t0 + Double(step) * 2)
        }
        let events = try store.events(from: day.start, to: day.end)
        XCTAssertEqual(Analyzer.summarize(events, in: day, tagger: Tagger(tags: [], rules: [])).total, 600, accuracy: 0.01)
        XCTAssertTrue(zip(events, events.dropFirst()).allSatisfy { abs($0.end.timeIntervalSince($1.start)) < 0.01 })
    }

    func testWhatIsNotRecordedIsNotCounted() throws {
        let store = try EventStore()
        let page = Sample(bundleID: "a", appName: "A", title: "Page")
        try store.heartbeat(page, at: t0)
        try store.heartbeat(page, at: t0 + 2)
        try store.finishLast(at: t0 + 3)
        // Five seconds in an app that is never recorded, then back.
        try store.heartbeat(page, at: t0 + 8, forceNew: true, follows: false)
        try store.heartbeat(page, at: t0 + 10)
        let events = try store.events(from: day.start, to: day.end)
        XCTAssertEqual(events.map { $0.duration.rounded() }, [3, 2])
        // For whoever reads the list it was one visit, of five seconds.
        let moments = Analyzer.moments(events, in: day)
        XCTAssertEqual(moments.count, 1)
        XCTAssertEqual(moments[0].seconds, 5, accuracy: 0.01)
    }

    func testEveryVisitIsListed() {
        let moments = Analyzer.moments([
            event(0, 60, title: "(2) Inbox", url: "https://mail.example.com/inbox"),
            event(60, 90, title: "(3) Inbox", url: "https://mail.example.com/inbox"),
            event(90, 120, title: "First video", url: "https://video.example.com/watch"),
            event(120, 180, title: "Second video", url: "https://video.example.com/watch"),
            event(180, 200, "com.apple.Notes", title: "List"),
            event(200, 230, title: "(3) Inbox", url: "https://mail.example.com/inbox"),
        ], in: day)
        XCTAssertEqual(moments.map(\.main.title), ["(2) Inbox", "First video", "Second video", "List", "(3) Inbox"])
        XCTAssertEqual(moments.map(\.seconds), [90, 30, 60, 20, 30])
        let sites = Analyzer.sites(moments)
        XCTAssertEqual(sites.map(\.label), ["mail.example.com", "video.example.com"])
        XCTAssertEqual(sites.map(\.visits), [2, 2])
        XCTAssertEqual(sites.map(\.seconds), [120, 90])
    }

    func testSaysWhatRanAtTheSameTime() {
        let moments = Analyzer.moments([event(0, 100, "editor", title: "a"), event(100, 200, "browser", title: "b"),
                                        event(0, 200, "editor", title: "c", device: "other")],
                                       background: [event(0, 90, "music", layer: .audio), event(110, 200, "call", layer: .mic),
                                                    event(0, 200, "browser", layer: .visible), event(0, 200, "hidden", layer: .open),
                                                    event(98, 100, "blip", layer: .audio)], in: day)
        XCTAssertEqual(moments.count, 3)
        XCTAssertEqual(moments.first { $0.main.title == "a" }?.alongside.map(\.bundleID), ["music", "browser"])
        // Its own window is not something else on screen.
        XCTAssertEqual(moments.first { $0.main.title == "b" }?.alongside.map(\.bundleID), ["call"])
        XCTAssertEqual(moments.first { $0.main.title == "c" }?.alongside, [])
    }

    func testSearchFindsAnyDay() throws {
        let store = try EventStore()
        try store.insert([event(-10 * 86_400, -10 * 86_400 + 60, title: "Привет, мир", url: "https://a.example/100%_done"),
                          event(0, 60, title: "Other", url: "https://b.example"), event(70, 80, title: "Hello", layer: .audio),
                          event(90, 95, title: "HELLO again")])
        XCTAssertEqual(try store.search("hello").map(\.title), ["HELLO again"])
        XCTAssertEqual(try store.search("привет").count, 1)
        XCTAssertEqual(try store.search("0%_d").count, 1)
        XCTAssertEqual(try store.search("%").count, 1)
        XCTAssertEqual(try store.search("  ").count, 0)
        XCTAssertEqual(try store.search("example").map(\.title), ["Other", "Привет, мир"])
        XCTAssertEqual(try store.search("example", device: "elsewhere").count, 0)
    }

    func testTwoMacsAtOnceAreNoticed() {
        let events = [event(0, 100), event(60, 160, device: "other"), event(200, 220)]
        XCTAssertEqual(Analyzer.overlap(events, in: day), 40, accuracy: 0.01)
        XCTAssertEqual(Analyzer.overlap(events.filter(\.isLocal), in: day), 0, accuracy: 0.01)
    }

    /// Every page works its figures out in its own way; they have to agree.
    func testAllFiguresOfADayAgree() throws {
        let store = try EventStore()
        let evening = Calendar.current.startOfDay(for: Date()).addingTimeInterval(21 * 3600)
        try store.insert(DemoData.events(now: evening, days: 9))
        let tagger = Tagger(tags: try store.tags(), rules: try store.rules())
        for back in 0..<8 {
            let start = Calendar.current.startOfDay(for: evening.addingTimeInterval(Double(-back) * 86_400))
            let day = Calendar.current.dateInterval(of: .day, for: start) ?? DateInterval(start: start, duration: 86_400)
            let events = try store.events(from: day.start, to: day.end)
            let summary = Analyzer.summarize(events, in: day, tagger: tagger)
            let report = Analyzer.report(events, in: day, tagger: tagger)
            let others: [(String, TimeInterval)] = [
                ("tags", summary.byTag.reduce(0) { $0 + $1.seconds }),
                ("apps", summary.byApp.reduce(0) { $0 + $1.seconds }),
                ("hours", summary.hourly.reduce(0) { $0 + $1.seconds }),
                ("report", report.total),
                ("heat", report.heat.reduce(0) { $0 + $1.seconds }),
                ("outline", Analyzer.tree(events, in: day, tagger: tagger, mode: .byTag).reduce(0) { $0 + $1.seconds }),
                ("lanes", Analyzer.gantt(events, in: day, tagger: tagger, grouping: .tag).rows.reduce(0) { $0 + $1.seconds }),
                ("stretches", Analyzer.blocks(events, in: day, tagger: tagger).flatMap(\.events).reduce(0) { $0 + $1.duration }),
                ("timeline", Analyzer.moments(events, in: day).reduce(0) { $0 + $1.seconds }),
                ("calendar", Analyzer.dayTotals(events, in: day, tagger: tagger)[day.start]?.total ?? 0),
            ]
            for (name, seconds) in others { XCTAssertEqual(seconds, summary.total, accuracy: 0.5, "\(name), \(back) days ago") }
        }
    }
}
