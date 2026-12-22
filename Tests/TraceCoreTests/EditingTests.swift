import GRDB
import XCTest
@testable import TraceCore

/// Correcting records, undo, rules with several conditions, projects,
/// backups and what the other Macs get to see of it all.
final class EditingTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trace-edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func event(_ app: String, _ from: TimeInterval, _ to: TimeInterval, title: String = "",
                       url: String? = nil, path: String? = nil) -> ActivityEvent {
        ActivityEvent(sample: Sample(bundleID: app.lowercased(), appName: app, title: title, path: path, url: url),
                      start: t0 + from, end: t0 + to)
    }

    private func all(_ store: EventStore) throws -> [ActivityEvent] { try store.events(from: t0 - 1e6, to: t0 + 1e6) }

    private func spans(_ store: EventStore) throws -> [String] {
        try all(store).map { "\($0.appName) \(Int($0.start.timeIntervalSince(t0)))-\(Int($0.end.timeIntervalSince(t0)))" }
    }

    private func tag(_ key: String, in store: EventStore) throws -> Tag {
        try XCTUnwrap(store.tags().first { $0.key == key })
    }

    // MARK: Undo

    func testDeletedRecordComesBackWithItsTags() throws {
        let store = try EventStore()
        try store.insert([event("Mail", 0, 60), event("Notes", 60, 120)])
        let mail = try XCTUnwrap(all(store).first)
        let dev = try tag("dev", in: store)
        try store.retagEvents(ids: [mail.id!], tagID: dev.id!)

        let change = try XCTUnwrap(store.recordingChange(calendar: utc) { try store.deleteEvent(id: mail.id!, calendar: utc) })
        XCTAssertEqual(try spans(store), ["Notes 60-120"])
        XCTAssertTrue(try store.manualTags().isEmpty)

        let redo = try XCTUnwrap(store.revert(change, calendar: utc))
        XCTAssertEqual(try all(store).first, mail)
        XCTAssertEqual(try store.tagger().primary(for: mail)?.key, "dev")

        let undoAgain = try XCTUnwrap(store.revert(redo, calendar: utc))
        XCTAssertEqual(try spans(store), ["Notes 60-120"])
        try store.revert(undoAgain, calendar: utc)
        XCTAssertEqual(try spans(store), ["Mail 0-60", "Notes 60-120"])
    }

    func testDeletedTagComesBackWithEverythingItHad() throws {
        let store = try EventStore()
        try store.insert([event("Mail", 0, 60)])
        let study = try tag("study", in: store)
        let id = try XCTUnwrap(study.id)
        try store.retagEvents(ids: [try XCTUnwrap(all(store)[0].id)], tagID: id)
        try store.setGoal(tagID: id, kind: .atLeast, minutes: 90, period: .week)
        try store.addSession(tagID: id, from: t0 + 10, to: t0 + 40)
        let before = (try store.tags(), try store.rules(), try store.goals(), try store.sessions(), try store.manualTags().count, try spans(store))

        let change = try XCTUnwrap(store.recordingChange(calendar: utc) { try store.deleteTag(id: id) })
        XCTAssertTrue(try store.goals().isEmpty)
        XCTAssertTrue(try store.sessions().isEmpty)
        try store.revert(change, calendar: utc)
        XCTAssertEqual(try store.tags(), before.0)
        XCTAssertEqual(Set(try store.rules()), Set(before.1))
        XCTAssertEqual(try store.goals(), before.2)
        XCTAssertEqual(try store.sessions(), before.3)
        XCTAssertEqual(try store.manualTags().count, before.4)
        XCTAssertEqual(try spans(store), before.5)
    }

    func testRecordingIsNotPartOfAChange() throws {
        let store = try EventStore()
        try store.insert([event("Mail", 0, 60)])
        let sample = Sample(bundleID: "xcode", appName: "Xcode", title: "A")
        let change = try store.recordingChange(calendar: utc) {
            try store.deleteEvent(id: try XCTUnwrap(all(store)[0].id), calendar: utc)
            try store.heartbeat(sample, at: t0 + 100)
            try store.heartbeat(sample, at: t0 + 102)
        }
        try store.heartbeat(sample, at: t0 + 104)
        try store.revert(try XCTUnwrap(change), calendar: utc)
        XCTAssertEqual(try spans(store), ["Mail 0-60", "Xcode 100-104"])
        XCTAssertNil(try store.recordingChange(calendar: utc) {})
    }

    func testUndoingASplitKeepsWhatWasRecordedSince() throws {
        let store = try EventStore()
        let sample = Sample(bundleID: "xcode", appName: "Xcode", title: "A")
        for second in stride(from: 0.0, through: 20, by: 2) { try store.heartbeat(sample, at: t0 + second) }
        let id = try XCTUnwrap(all(store)[0].id)
        let change = try XCTUnwrap(store.recordingChange(calendar: utc) { try store.splitEvent(id: id, at: t0 + 10) })
        for second in stride(from: 22.0, through: 40, by: 2) { try store.heartbeat(sample, at: t0 + second) }
        XCTAssertEqual(try spans(store), ["Xcode 0-10", "Xcode 10-40"])
        try store.revert(change, calendar: utc)
        XCTAssertEqual(try spans(store), ["Xcode 0-40"])
    }

    func testAFailedChangeLeavesNothingBehind() throws {
        struct Oops: Error {}
        let store = try EventStore()
        try store.insert([event("Mail", 0, 60)])
        XCTAssertThrowsError(try store.recordingChange(calendar: utc) {
            try store.deleteEvent(id: try XCTUnwrap(all(store)[0].id), calendar: utc)
            throw Oops()
        })
        XCTAssertEqual(try spans(store), ["Mail 0-60"])
    }

    // MARK: Editing records

    func testMovingARecordMakesTheOthersGiveWay() throws {
        let store = try EventStore()
        try store.insert([event("A", 0, 100), event("B", 100, 200), event("C", 200, 220), event("D", 220, 400)])
        let b = try XCTUnwrap(all(store).first { $0.appName == "B" })
        try store.setEventTime(id: b.id!, start: t0 + 50, end: t0 + 300)
        XCTAssertEqual(try spans(store), ["A 0-50", "B 50-300", "D 300-400"])
        // Inside a longer one: that one is left on both sides.
        try store.setEventTime(id: b.id!, start: t0 + 320, end: t0 + 340)
        XCTAssertEqual(try spans(store), ["A 0-50", "D 300-320", "B 320-340", "D 340-400"])
        try store.setEventTime(id: b.id!, start: t0 + 340, end: t0 + 320)
        XCTAssertEqual(try spans(store).count, 4)
    }

    func testSplitAndMerge() throws {
        let store = try EventStore()
        try store.insert([event("A", 0, 100), event("B", 100, 130), event("C", 200, 220)])
        let a = try XCTUnwrap(all(store).first)
        try store.retagEvents(ids: [a.id!], tagID: try XCTUnwrap(tag("dev", in: store).id))
        try store.splitEvent(id: a.id!, at: t0 + 40)
        try store.splitEvent(id: a.id!, at: t0 + 90)     // outside of it by now
        XCTAssertEqual(try spans(store), ["A 0-40", "A 40-100", "B 100-130", "C 200-220"])
        XCTAssertEqual(try store.manualTags().count, 2)

        let ids = try all(store).compactMap(\.id)
        XCTAssertNil(try store.mergeEvents(ids: [ids[0], ids[2]]))      // the second half lies in between
        XCTAssertEqual(try store.mergeEvents(ids: Array(ids.prefix(3))), ids[1])
        XCTAssertEqual(try spans(store), ["A 0-130", "C 200-220"])
        XCTAssertNil(try store.mergeEvents(ids: [ids[3]]))
    }

    func testRetaggingAStretchCutsAtItsEdges() throws {
        let store = try EventStore()
        try store.insert([event("A", 0, 100), event("B", 100, 200)])
        let study = try tag("study", in: store), dev = try tag("dev", in: store)
        try store.retagEvents(ids: try all(store).compactMap(\.id), tagID: dev.id!)
        try store.retag(from: t0 + 50, to: t0 + 150, tagID: study.id!)
        XCTAssertEqual(try spans(store), ["A 0-50", "A 50-100", "B 100-150", "B 150-200"])
        let tagger = try store.tagger()
        XCTAssertEqual(try all(store).map { tagger.primary(for: $0)?.key }, ["dev", "study", "study", "dev"])
        try store.clearManualTags(eventIDs: try all(store).compactMap(\.id))
        XCTAssertTrue(try store.manualTags().isEmpty)
    }

    func testErasingAStretchKeepsWhatIsAroundIt() throws {
        let store = try EventStore()
        var sound = event("Music", 0, 300)
        sound.layer = Layer.audio.rawValue
        try store.insert([event("A", 0, 100), event("B", 100, 200), event("C", 200, 300), sound])
        let change = try XCTUnwrap(store.recordingChange(calendar: utc) { try store.erase(from: t0 + 50, to: t0 + 250) })
        XCTAssertEqual(try spans(store), ["A 0-50", "C 250-300"])
        XCTAssertEqual(try store.background(from: t0, to: t0 + 300).map { Int($0.duration) }, [50, 50])
        try store.revert(change, calendar: utc)
        XCTAssertEqual(try spans(store), ["A 0-100", "B 100-200", "C 200-300"])
    }

    func testTimeAwayFillsOnlyTheGaps() throws {
        let store = try EventStore()
        let sample = Sample(bundleID: "mail", appName: "Mail")
        try store.insert([event("Mail", 0, 100), event("Mail", 300, 400)])
        XCTAssertEqual(try store.gaps(from: t0 - 50, to: t0 + 450).map { Int($0.duration) }, [50, 200, 50])
        XCTAssertEqual(try store.gaps(from: t0 - 50, to: t0 + 450, atLeast: 60).count, 1)
        let comm = try tag("comm", in: store)
        let added = try store.addOffline(from: t0 + 50, to: t0 + 450, title: " Review ", tagID: comm.id)
        XCTAssertEqual(added.map { Int($0.duration) }, [200, 50])
        XCTAssertTrue(added.allSatisfy { $0.isOffline && $0.title == "Review" })
        XCTAssertEqual(try store.tagger().primary(for: added[0])?.key, "comm")
        XCTAssertTrue(try store.gaps(from: t0, to: t0 + 450).isEmpty)
        try store.setOfflineTitle(id: added[0].id!, title: "Lunch")
        XCTAssertEqual(try all(store).filter(\.isOffline).map(\.title), ["Lunch", "Review"])
        // Recording goes on with its own record, not with the one just added.
        try store.heartbeat(sample, at: t0 + 452)
        try store.heartbeat(sample, at: t0 + 454)
        XCTAssertEqual(try spans(store).suffix(2), ["Offline 400-450", "Mail 452-454"])
    }

    func testAddingToThePastDoesNotDisturbRecording() throws {
        let store = try EventStore()
        let sample = Sample(bundleID: "mail", appName: "Mail")
        try store.heartbeat(sample, at: t0 + 1000)
        try store.heartbeat(sample, at: t0 + 1010)
        try store.addOffline(from: t0, to: t0 + 900, title: "Reading", tagID: nil)
        try store.heartbeat(sample, at: t0 + 1012)
        XCTAssertEqual(try spans(store), ["Offline 0-900", "Mail 1000-1012"])
        try store.trimLast(to: t0 + 1005)
        XCTAssertEqual(try spans(store), ["Offline 0-900", "Mail 1000-1005"])
    }

    // MARK: Rules

    func testRuleNeedsAllItsConditions() throws {
        let store = try EventStore()
        let study = try store.addTag(name: "Paper", colorIndex: 1)
        let rule = try XCTUnwrap(store.saveRule(tagID: study.id!, conditions: [
            RuleCondition(field: .app, op: .equals, value: "Safari"), RuleCondition(field: .title, op: .contains, value: " arxiv "),
            RuleCondition(field: .url, op: .contains, value: " "),
        ]))
        XCTAssertEqual(rule.conditions.count, 2)
        let tagger = try store.tagger()
        XCTAssertEqual(tagger.automatic(for: event("Safari", 0, 1, title: "arXiv 1234")).first?.name, "Paper")
        XCTAssertNotEqual(tagger.automatic(for: event("Safari", 0, 1, title: "News")).first?.name, "Paper")
        XCTAssertNotEqual(tagger.automatic(for: event("Mail", 0, 1, title: "arXiv 1234")).first?.name, "Paper")
        XCTAssertEqual(try store.rules().first { $0.id == rule.id }, rule)

        try store.saveRule(id: rule.id, tagID: study.id!, conditions: [RuleCondition(field: .app, op: .equals, value: "Mail")])
        XCTAssertEqual(try store.rules().filter { $0.tagID == study.id }.map(\.conditions.count), [1])
        XCTAssertNil(try store.saveRule(tagID: study.id!, conditions: []))
    }

    func testPreviewSaysWhatARuleWouldChange() throws {
        let store = try EventStore()
        try store.insert([event("Safari", 0, 60, url: "https://example.org/a"), event("Safari", 60, 180, url: "https://example.org/b"),
                          event("Mail", 180, 200)])
        let study = try tag("study", in: store)
        let events = try all(store)
        try store.retagEvents(ids: [events[0].id!], tagID: try XCTUnwrap(tag("dev", in: store).id))
        let preview = Analyzer.preview([RuleCondition(field: .url, op: .contains, value: "example.org")], tagID: study.id!,
                                       on: events, tagger: try store.tagger())
        XCTAssertEqual(preview.count, 2)
        XCTAssertEqual(preview.seconds, 180, accuracy: 0.001)
        XCTAssertEqual(preview.changed, 120, accuracy: 0.001)       // the first one was tagged by hand
        XCTAssertEqual(preview.examples.map(\.label), ["Safari · example.org"])
    }

    func testRepeatedManualTagsSuggestARule() throws {
        let store = try EventStore()
        let study = try tag("study", in: store), dev = try tag("dev", in: store)
        try store.insert([event("Reader", 0, 60), event("Reader", 5000, 5060), event("Reader", 10_000, 10_060),
                          event("Notes", 100, 200), event("Notes", 210, 300), event("Notes", 310, 400)])
        let events = try all(store)
        try store.retagEvents(ids: events.compactMap(\.id), tagID: study.id!)
        let found = Analyzer.suggestions(events, tagger: try store.tagger())
        XCTAssertEqual(found.map(\.label), ["Reader"])      // Notes was one sitting
        XCTAssertEqual(found.first?.count, 3)
        try store.retagEvents(ids: [try XCTUnwrap(events.last?.id)], tagID: dev.id!)
        XCTAssertTrue(Analyzer.suggestions(events, tagger: try store.tagger()).isEmpty)
        try store.retagEvents(ids: [try XCTUnwrap(events.last?.id)], tagID: study.id!)
        try store.saveRule(tagID: study.id!, conditions: [found[0].condition])
        XCTAssertTrue(Analyzer.suggestions(events, tagger: try store.tagger()).isEmpty)
    }

    // MARK: Projects

    func testProjectsCanBeRenamedMergedAndGivenSites() throws {
        let store = try EventStore()
        let resolver = ProjectResolver(home: "/Users/me") { _ in false }
        let a = "/Users/me/Developer/App", b = "/Users/lab/Developer/App", c = "/Users/me/Developer/Old"
        let events = [event("Xcode", 0, 60, path: a + "/x.swift"), event("Xcode", 60, 180, path: b + "/x.swift"),
                      event("Xcode", 180, 200, path: c + "/x.swift"), event("Safari", 200, 230, url: "https://www.github.com/me/app/issues"),
                      event("Safari", 230, 240, url: "https://github.com/me/application")]
        let day = DateInterval(start: t0, duration: 1000)
        func totals() throws -> [String: Int] {
            resolver.apply(try store.projectInfos(), sites: try store.projectSites())
            let report = Analyzer.report(events, in: day, tagger: try store.tagger(), calendar: utc, projects: resolver)
            return Dictionary(uniqueKeysWithValues: report.projects.map { ($0.id + "=" + $0.label, Int($0.seconds)) })
        }
        // Two folders of the same name are two projects.
        XCTAssertEqual(try totals(), [a + "=App": 60, b + "=App": 120, c + "=Old": 20])
        try store.mergeProject(id: c, into: b)
        try store.mergeProject(id: b, into: a)
        try store.renameProject(id: a, to: "My app")
        try store.setProject(a, forSite: "github.com/me/app")
        XCTAssertEqual(try totals(), [a + "=My app": 230])
        XCTAssertTrue(ActivityFilter.project(a, "My app").includes(events[2], projects: resolver))
        XCTAssertFalse(ActivityFilter.project(a, "My app").includes(events[4], projects: resolver))
        // The other way round: the one that was part of it now leads.
        try store.mergeProject(id: a, into: b)
        XCTAssertEqual(try totals(), [b + "=App": 230])
        try store.mergeProject(id: a, into: nil)
        try store.mergeProject(id: c, into: nil)
        try store.renameProject(id: a, to: "")
        try store.setProject(nil, forSite: "github.com/me/app")
        XCTAssertEqual(try totals(), [a + "=App": 60, b + "=App": 120, c + "=Old": 20])
        XCTAssertTrue(try store.projectInfos().isEmpty)
    }

    func testSitesMatchWholeNames() {
        XCTAssertEqual(ProjectResolver.address("https://www.Example.org/Docs/"), "example.org/docs")
        XCTAssertTrue(ProjectResolver.site("example.org", covers: "docs.example.org/a"))
        XCTAssertTrue(ProjectResolver.site("example.org", covers: "example.org:8080/a"))
        XCTAssertFalse(ProjectResolver.site("example.org", covers: "myexample.org"))
        XCTAssertFalse(ProjectResolver.site("github.com/me/app", covers: "github.com/me/apple"))
    }

    // MARK: Numbers

    func testARunningPeriodIsComparedWithTheSameStretchBefore() {
        let monday = utc.date(from: DateComponents(year: 2026, month: 12, day: 21))!
        let week = DateInterval(start: monday, duration: 7 * 86_400), last = DateInterval(start: monday - 7 * 86_400, duration: 7 * 86_400)
        XCTAssertEqual(Analyzer.comparable(last, with: week, now: monday + 100_000, calendar: utc),
                       DateInterval(start: last.start, duration: 100_000))
        XCTAssertEqual(Analyzer.comparable(last, with: week, now: week.end, calendar: utc), last)
        XCTAssertEqual(Analyzer.comparable(last, with: week, now: monday - 5, calendar: utc).duration, 0)
        // 31 March against February: all of February, not more.
        let march = utc.dateInterval(of: .month, for: utc.date(from: DateComponents(year: 2026, month: 3, day: 5))!)!
        let february = utc.dateInterval(of: .month, for: utc.date(from: DateComponents(year: 2026, month: 2, day: 5))!)!
        XCTAssertEqual(Analyzer.comparable(february, with: march, now: march.end - 60, calendar: utc), february)
        // The same day of the year, leap year or not.
        let y28 = utc.dateInterval(of: .year, for: utc.date(from: DateComponents(year: 2028, month: 3, day: 5))!)!
        let y27 = utc.dateInterval(of: .year, for: utc.date(from: DateComponents(year: 2027, month: 3, day: 5))!)!
        let now = utc.date(from: DateComponents(year: 2028, month: 6, day: 10, hour: 12))!
        XCTAssertEqual(Analyzer.comparable(y27, with: y28, now: now, calendar: utc).end,
                       utc.date(from: DateComponents(year: 2027, month: 6, day: 10, hour: 12)))
    }

    func testOpenAppsKeepTheirOwnColour() throws {
        let store = try EventStore()
        var front = event("Tool", 0, 100)
        front.category = "public.app-category.developer-tools"
        try store.insert([front])
        try store.addSession(tagID: try XCTUnwrap(tag("games", in: store).id), from: t0, to: t0 + 5000)
        for second in stride(from: 0.0, through: 200, by: 10) {
            try store.backgroundHeartbeat([("tool", "Tool", .visible), ("other", "Other", .open)],
                                          categories: ["other": "public.app-category.social-networking"], at: t0 + second)
        }
        let day = DateInterval(start: t0 - 10, duration: 10_000)
        let gantt = Analyzer.gantt(try all(store), background: try store.background(from: day.start, to: day.end), in: day,
                                   tagger: try store.tagger(), grouping: .tag)
        XCTAssertEqual(gantt.rows.map { $0.tag?.key }, ["games"])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: gantt.open.map { ($0.label, $0.tag?.key) }), ["Tool": "dev", "Other": "comm"])
    }

    func testGoalsSayWhenTheyNeedAttention() {
        let least = Goal(tagID: 1, kind: .atLeast, minutes: 60), most = Goal(tagID: 1, kind: .atMost, minutes: 60)
        XCTAssertNil(least.alert(at: 3500))
        XCTAssertEqual(least.alert(at: 3600), .reached)
        XCTAssertNil(most.alert(at: 2800))
        XCTAssertEqual(most.alert(at: 2880), .nearLimit)
        XCTAssertEqual(most.alert(at: 3601), .overLimit)
        XCTAssertNil(Goal(tagID: 1, kind: .atMost, minutes: 600).alert(at: 34_000))      // more than a quarter hour left
    }

    // MARK: Speed

    func testARecordLongerThanADayIsFoundOnEachOfItsDays() throws {
        let store = try EventStore()
        let day = 86400.0
        try store.insert([ActivityEvent(sample: Sample(bundleID: "a", appName: "Long"), start: t0, end: t0 + 5 * day),
                          ActivityEvent(sample: Sample(bundleID: "b", appName: "Short"), start: t0 + 3 * day - 60, end: t0 + 3 * day + 60),
                          ActivityEvent(sample: Sample(bundleID: "c", appName: "Before"), start: t0 + 3 * day - 600, end: t0 + 3 * day)])
        XCTAssertEqual(try store.events(from: t0 + 3 * day, to: t0 + 4 * day).map(\.appName), ["Long", "Short"])
        XCTAssertEqual(try store.events(from: t0 + 5 * day, to: t0 + 6 * day).count, 0)
    }

    /// Opening a day must not take longer the more days there are.
    func testAPeriodIsLookedUpInAnIndexFromBothEnds() throws {
        let queue = try DatabaseQueue()
        try EventStore.migrator.migrate(queue)
        let plan = try queue.read { db -> [String] in
            let request = EventStore.overlapping(t0, t0 + 86400).filter(EventStore.own && Column("layer") == 0)
            let statement = try request.makePreparedRequest(db).statement
            return try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + statement.sql, arguments: statement.arguments).map { $0["detail"] }
        }
        XCTAssertTrue(plan.contains { $0.contains("event_on_start (start>? AND start<?)") }, "\(plan)")
        XCTAssertTrue(plan.contains { $0.contains("event_long") }, "\(plan)")
    }

    // MARK: Older versions, other Macs, backups

    /// A database as 0.4.4 left it.
    private func oldDatabase(at url: URL) throws {
        let queue = try DatabaseQueue(path: url.path)
        try EventStore.migrator.migrate(queue, upTo: "v7")
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO tag (id, key, name, colorIndex, enabled, sortOrder, role) VALUES (1, 'dev', 'Development', 0, 1, 0, 1), (2, NULL, '论文', 1, 1, 1, 0);
                INSERT INTO rule (tagID, field, op, value) VALUES (1, 'category', 'contains', 'developer-tools');
                INSERT INTO goal (tagID, kind, minutes) VALUES (1, 'atLeast', 120);
                INSERT INTO meta (key, value) VALUES ('presetsVersion', '2');
                """)
            for (id, layer, category) in [(1, 0, "public.app-category.developer-tools"), (2, 4, nil)] as [(Int, Int, String?)] {
                try db.execute(sql: """
                    INSERT INTO event (id, start, end, bundleID, appName, category, title, layer, device) VALUES (?, ?, ?, 'xcode', 'Xcode', ?, '', ?, '')
                    """, arguments: [id, t0, t0 + 100, category, layer])
            }
            try db.execute(sql: "INSERT INTO eventTag (eventID, tagID, removed) VALUES (1, 2, 0)")
        }
        try queue.close()
    }

    func testAnOlderDatabaseIsCopiedAndUpdated() throws {
        let folder = try tempFolder()
        let file = folder.appendingPathComponent("trace.sqlite"), copy = folder.appendingPathComponent("copies/before.sqlite")
        try oldDatabase(at: file)
        let store = try EventStore(path: file.path, copyBeforeUpdate: copy)
        XCTAssertEqual(try store.background(from: t0, to: t0 + 100).first?.category, "public.app-category.developer-tools")
        XCTAssertEqual(try store.goals().map(\.period), [.day])
        XCTAssertNotNil(try store.tags().first { $0.key == nil }?.uid)
        XCTAssertEqual(try store.rules().first?.conditions.count, 1)
        XCTAssertEqual(try store.meta("dirtyDays"), SyncEngine.dayKey(t0))
        XCTAssertEqual(try EventStore.inspectBackup(at: copy).records, 1)
        // Opened once more there is nothing to update, so nothing is copied.
        try FileManager.default.removeItem(at: copy)
        _ = try EventStore(path: file.path, copyBeforeUpdate: copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    func testBackupAndRestore() throws {
        let folder = try tempFolder()
        let file = folder.appendingPathComponent("backup.sqlite")
        let store = try EventStore()
        try store.insert([event("Mail", 0, 60)])
        try store.addTag(name: "Mine", colorIndex: 2)
        try store.backup(to: file)
        try store.backup(to: file)          // replaces the first
        XCTAssertEqual(try EventStore.inspectBackup(at: file).records, 1)

        try store.deleteAllEvents()
        try store.insert([event("Notes", 0, 10)])
        try store.restore(from: file)
        XCTAssertEqual(try spans(store), ["Mail 0-60"])
        XCTAssertTrue(try store.tags().contains { $0.name == "Mine" })
        XCTAssertEqual(try store.meta("fullExport"), "1")
        // Undo works on the restored database too.
        let change = try XCTUnwrap(store.recordingChange(calendar: utc) { try store.deleteEvent(id: try XCTUnwrap(all(store)[0].id)) })
        try store.revert(change, calendar: utc)
        XCTAssertEqual(try spans(store), ["Mail 0-60"])

        let other = folder.appendingPathComponent("other.sqlite")
        try Data("not a database".utf8).write(to: other)
        XCTAssertThrowsError(try store.restore(from: other)) { XCTAssertEqual($0 as? BackupError, .notTrace) }
        XCTAssertEqual(try spans(store), ["Mail 0-60"])

        // One from before 1.0 is brought up to date on the way in.
        let old = folder.appendingPathComponent("old.sqlite")
        try oldDatabase(at: old)
        try store.restore(from: old)
        XCTAssertEqual(try spans(store), ["Xcode 0-100"])
        XCTAssertNoThrow(try store.projectInfos())
    }

    func testEditsReachTheOtherMac() throws {
        let folder = try tempFolder()
        let a = try EventStore(), b = try EventStore()
        func sync(_ now: Date) throws {
            _ = try SyncEngine(store: a, folder: folder, deviceID: "a", deviceName: "A", calendar: utc).sync(now: now)
            _ = try SyncEngine(store: b, folder: folder, deviceID: "b", deviceName: "B", calendar: utc).sync(now: now)
        }
        try a.insert([event("Mail", 0, 60), event("Notes", 60, 120)])
        let mine = try a.addTag(name: "Mine", colorIndex: 2)
        try a.saveRule(tagID: mine.id!, conditions: [RuleCondition(field: .app, op: .equals, value: "x"), RuleCondition(field: .title, op: .contains, value: "y")])
        try a.setGoal(tagID: mine.id!, kind: .atMost, minutes: 300, period: .week)
        try a.renameProject(id: "/p", to: "P")
        try a.setProject("/p", forSite: "example.org")
        try a.retagEvents(ids: [try XCTUnwrap(all(a)[0].id)], tagID: mine.id!)
        try a.addOffline(from: t0 + 200, to: t0 + 300, title: "Lunch", tagID: mine.id)
        try sync(t0 + 1000)
        func primaries() throws -> [String?] { let tagger = try b.tagger(); return try all(b).map { tagger.primary(for: $0)?.name } }
        XCTAssertEqual(try spans(b), ["Mail 0-60", "Notes 60-120", "Offline 200-300"])
        XCTAssertEqual(try primaries().filter { $0 == "Mine" }.count, 2)
        XCTAssertEqual(try b.rules().filter { $0.also != nil }.map(\.conditions.count), [2])
        XCTAssertEqual(try b.goals().map(\.period), [.week])
        XCTAssertEqual(try b.projectInfos().map(\.name), ["P"])
        XCTAssertEqual(try b.projectSites().map(\.host), ["example.org"])

        // Renaming the tag keeps the records on it, weeks later as well.
        Thread.sleep(forTimeInterval: 0.6)      // edits this close together count as one
        try a.renameTag(id: mine.id!, to: "Ours", language: "en")
        try sync(t0 + 30 * 86_400)
        XCTAssertEqual(try primaries().filter { $0 == "Ours" }.count, 2)

        // Undoing on one Mac reaches the other, however old the day is.
        let change = try XCTUnwrap(a.recordingChange(calendar: utc) { try a.deleteEvent(id: try XCTUnwrap(all(a)[0].id), calendar: utc) })
        try sync(t0 + 30 * 86_400 + 60)
        XCTAssertEqual(try spans(b).count, 2)
        try a.revert(change, calendar: utc)
        try sync(t0 + 30 * 86_400 + 120)
        XCTAssertEqual(try spans(b).count, 3)
    }

    func testTaggingFromAnOlderMacKeepsWhatItDoesNotKnow() throws {
        let store = try EventStore()
        let dev = try tag("dev", in: store)
        try store.saveRule(tagID: dev.id!, conditions: [RuleCondition(field: .app, op: .equals, value: "x"), RuleCondition(field: .title, op: .contains, value: "y")])
        try store.setGoal(tagID: dev.id!, kind: .atLeast, minutes: 600, period: .week)
        try store.renameProject(id: "/p", to: "P")
        var old = try XCTUnwrap(store.taggingSnapshot())
        old.format = nil; old.projects = nil; old.projectSites = nil
        for index in old.tags.indices { old.tags[index].combined = nil; old.tags[index].weekGoal = nil; old.tags[index].uid = nil }
        try store.applyTagging(old)
        XCTAssertEqual(try store.rules().filter { $0.also != nil }.count, 1)
        XCTAssertEqual(try store.goals().map(\.period), [.week])
        XCTAssertEqual(try store.projectInfos().count, 1)
    }

    func testWhatIsInFrontCountsByRulesSessionOrHand() throws {
        let store = try EventStore()
        let fun = try tag("fun", in: store), games = try tag("games", in: store), study = try tag("study", in: store)
        let video = Sample(bundleID: "com.apple.Safari", appName: "Safari", title: "Chess", url: "https://www.youtube.com/watch")
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertEqual(try store.tagger().counting(video, at: start, latest: nil), .init(tag: fun, source: .rules, automatic: fun))

        // While a session runs it decides; once it has ended the rules do,
        // though the latest record still belongs to it.
        try store.startSession(tagID: games.id!, at: start)
        try store.insert([ActivityEvent(sample: video, start: start, end: start.addingTimeInterval(600))])
        let latest = try XCTUnwrap(store.events(from: start, to: start.addingTimeInterval(900)).last)
        XCTAssertEqual(try store.tagger().counting(video, at: start.addingTimeInterval(600), latest: latest), .init(tag: games, source: .session, automatic: fun))
        try store.endSession(at: start.addingTimeInterval(610))
        XCTAssertEqual(try store.tagger().counting(for: latest), .init(tag: games, source: .session, automatic: fun))
        XCTAssertEqual(try store.tagger().counting(video, at: start.addingTimeInterval(700), latest: latest), .init(tag: fun, source: .rules, automatic: fun))

        // A tag put on the record by hand stays, but only for the same thing.
        try store.setManualTag(eventID: latest.id!, tagID: study.id!, removed: false)
        XCTAssertEqual(try store.tagger().counting(video, at: start.addingTimeInterval(700), latest: latest), .init(tag: study, source: .hand, automatic: fun))
        let other = Sample(bundleID: "com.apple.Chess", appName: "Chess")
        XCTAssertEqual(try store.tagger().counting(other, at: start.addingTimeInterval(700), latest: latest), .init(tag: games, source: .rules, automatic: games))
    }
}
