import Foundation
import GRDB

/// Why a database could not be opened for reading.
public enum StoreError: Error, Equatable {
    /// There is no database at this path.
    case missing(String)
    /// The database was written by an older Trace and has not been updated yet.
    case outdated
}

/// Local SQLite storage for events, tags and rules.
public final class EventStore: @unchecked Sendable {
    let db: DatabaseQueue
    /// A change is being recorded for undo. Only touched inside `db`.
    var isRecordingChange = false

    /// Opens (or creates) the database file at `path`. A database from an
    /// older version is copied to `copyBeforeUpdate` before it is brought up
    /// to date.
    public init(path: String, copyBeforeUpdate: URL? = nil) throws {
        db = try DatabaseQueue(path: path)
        if let copyBeforeUpdate, try needsUpdate() { try? backup(to: copyBeforeUpdate) }
        try migrate()
    }

    /// In-memory database, for tests.
    public init() throws {
        db = try DatabaseQueue()
        try migrate()
    }

    /// Opens an existing database for reading only: nothing is created,
    /// migrated or written, so it is safe beside a running Trace.
    public init(readingAt path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else { throw StoreError.missing(path) }
        var configuration = Configuration()
        configuration.readonly = true
        // Trace writes every couple of seconds; wait for it instead of failing.
        configuration.busyMode = .timeout(5)
        db = try DatabaseQueue(path: path, configuration: configuration)
        guard try db.read({ try Self.migrator.hasCompletedMigrations($0) }) else { throw StoreError.outdated }
    }

    func migrate() throws {
        try Self.migrator.migrate(db)
        try seedPresetsIfNeeded()
        try addNewPresetRules()
        try db.write { db in try Self.installChangeLog(db) }
    }

    /// Whether the database holds records from an older version.
    private func needsUpdate() throws -> Bool {
        try db.read { db in try db.tableExists("event") && !Self.migrator.hasCompletedMigrations(db) }
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "event") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("start", .datetime).notNull().indexed()
                t.column("end", .datetime).notNull().indexed()
                t.column("bundleID", .text).notNull()
                t.column("appName", .text).notNull()
                t.column("category", .text)
                t.column("title", .text).notNull()
                t.column("path", .text)
                t.column("url", .text)
            }
            try db.create(table: "tag") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("key", .text).unique()
                t.column("name", .text).notNull()
                t.column("colorIndex", .integer).notNull()
                t.column("enabled", .boolean).notNull().defaults(to: true)
                t.column("sortOrder", .integer).notNull()
            }
            try db.create(table: "rule") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("tagID", .integer).notNull().indexed()
                    .references("tag", onDelete: .cascade)
                t.column("field", .text).notNull()
                t.column("op", .text).notNull()
                t.column("value", .text).notNull()
            }
        }
        migrator.registerMigration("v2") { db in
            try db.create(table: "eventTag") { t in
                t.column("eventID", .integer).notNull().references("event", onDelete: .cascade)
                t.column("tagID", .integer).notNull().references("tag", onDelete: .cascade)
                t.column("removed", .boolean).notNull().defaults(to: false)
                t.primaryKey(["eventID", "tagID"])
            }
        }
        migrator.registerMigration("v3") { db in
            try db.alter(table: "event") { t in
                t.add(column: "device", .text).notNull().defaults(to: "")
                t.add(column: "syncDay", .text)
            }
            try db.create(index: "event_on_device", on: "event", columns: ["device", "syncDay"])
            try db.create(table: "device") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("lastSeen", .datetime)
            }
            // What has been read from each other Mac's day files.
            try db.create(table: "syncState") { t in
                t.column("device", .text).notNull()
                t.column("day", .text).notNull()
                t.column("stamp", .text).notNull()
                t.primaryKey(["device", "day"])
            }
            try db.create(table: "meta") { t in
                t.primaryKey("key", .text)
                t.column("value", .text).notNull()
            }
            // A database that already has tags may have been customised, so
            // its tagging counts as edited now; a brand-new one does not.
            if try Tag.fetchCount(db) > 0 {
                try Self.setMeta(db, "taggingUpdated", String(Date().timeIntervalSince1970))
            }
        }
        migrator.registerMigration("v4") { db in
            try db.alter(table: "device") { t in t.add(column: "alias", .text) }
        }
        migrator.registerMigration("v5") { db in
            try db.alter(table: "event") { t in t.add(column: "layer", .integer).notNull().defaults(to: 0) }
            try db.alter(table: "tag") { t in t.add(column: "role", .integer).notNull().defaults(to: 0) }
            for key in ["dev", "study", "design", "office"] {
                try db.execute(sql: "UPDATE tag SET role = 1 WHERE key = ?", arguments: [key])
            }
            try db.execute(sql: "UPDATE tag SET role = 1 WHERE key IS NULL")
            try db.execute(sql: "UPDATE tag SET role = 2 WHERE key IN ('fun', 'games')")
            try db.create(table: "goal") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("tagID", .integer).notNull().unique().references("tag", onDelete: .cascade)
                t.column("kind", .text).notNull()
                t.column("minutes", .integer).notNull()
            }
        }
        migrator.registerMigration("v6") { db in
            try db.create(table: "session") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("tagID", .integer).notNull().references("tag", onDelete: .cascade)
                t.column("start", .datetime).notNull().indexed()
                t.column("end", .datetime)
                t.column("targetMinutes", .integer)
                t.column("device", .text).notNull().defaults(to: "")
            }
        }
        migrator.registerMigration("v7") { db in
            try db.alter(table: "tag") { t in t.add(column: "names", .text) }
            // A renamed preset showed its new name in every language. Keep
            // that name for the language it is written in, and let the
            // others show the preset's own name again.
            let defaults = Dictionary(uniqueKeysWithValues: Presets.all.map { ($0.key, $0.name) })
            for row in try Row.fetchAll(db, sql: "SELECT id, key, name FROM tag WHERE key IS NOT NULL") {
                let key: String = row["key"], name: String = row["name"]
                guard let original = defaults[key], name != original else { continue }
                let names = [Tag.language(of: name): name]
                let json = String(data: try JSONEncoder().encode(names), encoding: .utf8)
                try db.execute(sql: "UPDATE tag SET name = ?, names = ? WHERE id = ?",
                               arguments: [original, json, row["id"] as Int64])
            }
        }
        migrator.registerMigration("v8") { db in
            try db.alter(table: "rule") { t in t.add(column: "also", .text) }
            try db.alter(table: "goal") { t in t.add(column: "period", .text).notNull().defaults(to: Goal.Period.day.rawValue) }
            try db.alter(table: "tag") { t in t.add(column: "uid", .text) }
            for id in try Int64.fetchAll(db, sql: "SELECT id FROM tag WHERE key IS NULL") {
                try db.execute(sql: "UPDATE tag SET uid = ? WHERE id = ?", arguments: [UUID().uuidString.lowercased(), id])
            }
            try db.create(table: "project") { t in
                t.primaryKey("id", .text)
                t.column("name", .text)
                t.column("into", .text)
            }
            try db.create(table: "projectSite") { t in
                t.primaryKey("host", .text)
                t.column("project", .text).notNull()
            }
            // Records of sound, calls and open apps were stored without the
            // app's category, so the rules could not tag them. Where the app
            // was also in front once, its category is known.
            let known = try Row.fetchAll(db, sql: """
                SELECT bundleID, MAX(category) AS category FROM event
                WHERE layer = 0 AND category IS NOT NULL AND category <> '' GROUP BY bundleID
                """)
            for row in known {
                try db.execute(sql: "UPDATE event SET category = ? WHERE layer > 0 AND category IS NULL AND bundleID = ?",
                               arguments: [row["category"] as String, row["bundleID"] as String])
            }
            // Tags put on by hand now travel to the other Macs with their day.
            let tagged = try Date.fetchAll(db, sql: """
                SELECT DISTINCT event.start FROM event JOIN eventTag ON eventTag.eventID = event.id WHERE event.device = ''
                """)
            try markDirty(db, days: Set(tagged.map { SyncEngine.dayKey($0) }))
        }
        migrator.registerMigration("v9") { db in
            // The few records longer than a day, so that `overlapping` can
            // look at one day before a period instead of at all records.
            try db.execute(sql: "CREATE INDEX event_long ON event(start) WHERE julianday(\"end\") - julianday(start) > 1")
            try db.create(index: "event_on_bundle", on: "event", columns: ["bundleID", "layer"])
        }
        return migrator
    }

    // MARK: Events

    /// Records that `sample` was observed at `now`.
    ///
    /// If the latest event describes the same thing and ended at most `pulse`
    /// seconds ago, it is extended; otherwise a new event starts. This keeps one
    /// row per stay instead of one row per sample.
    @discardableResult
    ///
    /// `forceNew` starts a new event even if nothing changed, so that a
    /// session boundary falls between two events instead of inside one.
    ///
    /// Moving on to something else also ends the record before it at `now`:
    /// samples are a couple of seconds apart, and with hundreds of changes a
    /// day the time between them would add up to minutes nobody accounts for.
    /// `follows` is false when something that is not recorded came in between.
    public func heartbeat(_ sample: Sample, at now: Date, pulse: TimeInterval = 15,
                          forceNew: Bool = false, follows: Bool = true) throws -> ActivityEvent {
        try writeQuietly { db in
            if follows, var last = try Self.latest(db, at: now, pulse: pulse) {
                last.end = now
                try last.update(db)
                if !forceNew, last.matches(sample) { return last }
            }
            var event = ActivityEvent(sample: sample, start: now, end: now)
            try event.insert(db)
            return event
        }
    }

    /// The record still running at `now`.
    private static func latest(_ db: Database, at now: Date, pulse: TimeInterval) throws -> ActivityEvent? {
        guard let last = try ActivityEvent.filter(own && Column("layer") == 0)
            .order(Column("start").desc, Column("id").desc).fetchOne(db),
              // What was written down by hand ends when the user said.
              !last.isOffline, now >= last.end, now.timeIntervalSince(last.end) <= pulse else { return nil }
        return last
    }

    /// Ends the running record at `now`, when what comes next is not recorded.
    public func finishLast(at now: Date, pulse: TimeInterval = 15) throws {
        try writeQuietly { db in
            guard var last = try Self.latest(db, at: now, pulse: pulse) else { return }
            last.end = now
            try last.update(db)
        }
    }

    /// Cuts the latest event back to `date`, used when the user turns out to
    /// have been idle since then.
    public func trimLast(to date: Date) throws {
        try writeQuietly { db in
            guard var last = try ActivityEvent.filter(Self.own && Column("layer") == 0)
                .order(Column("start").desc, Column("id").desc).fetchOne(db),
                  last.end > date else { return }
            last.end = max(last.start, date)
            try last.update(db)
        }
    }

    /// This Mac's own records. The plus keeps SQLite from going through the
    /// index on the device, which holds nearly every record.
    static let own = SQL("+device = ''").sqlExpression

    /// What overlaps `[from, to)`, oldest first. Almost every record is shorter
    /// than a day, so those that began up to a day before the period are looked
    /// at, and the longer ones have an index of their own.
    static func overlapping(_ from: Date, _ to: Date) -> QueryInterfaceRequest<ActivityEvent> {
        ActivityEvent
            .filter(literal: """
                "end" > \(from) AND ((start >= \(from.addingTimeInterval(-86400)) AND start < \(to))
                    OR (julianday("end") - julianday(start) > 1 AND start < \(to)))
                """)
            .order(literal: "+start")
    }

    /// Events overlapping `[from, to)`, oldest first.
    public func events(from: Date, to: Date) throws -> [ActivityEvent] {
        try db.read { db in
            try Self.overlapping(from, to).filter(Column("layer") == 0).fetchAll(db)
        }
    }

    /// Records of any day with `text` in their app, title, file or address,
    /// the latest first. `device` narrows it to one Mac.
    public func search(_ text: String, device: String? = nil, limit: Int = 1000) throws -> [ActivityEvent] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        // The database only knows the case of English letters.
        let spellings = Set([needle, needle.lowercased(), needle.uppercased(), needle.prefix(1).uppercased() + needle.dropFirst().lowercased()])
        let patterns = (needle.allSatisfy(\.isASCII) ? [needle] : Array(spellings)).map { word in
            "%" + ["\\", "%", "_"].reduce(word) { $0.replacingOccurrences(of: $1, with: "\\" + $1) } + "%"
        }
        let matches = patterns.map { pattern in
            ["appName", "title", "path", "url"].map { Column($0).like(pattern, escape: "\\") }.joined(operator: .or)
        }.joined(operator: .or)
        return try db.read { db in
            var request = ActivityEvent.filter(Column("layer") == 0).filter(matches)
            if let device { request = request.filter(Column("device") == device) }
            return try request.order(Column("start").desc).limit(limit).fetchAll(db)
        }
    }

    /// When the first record begins.
    public func firstRecord() throws -> Date? {
        try db.read { db in
            try ActivityEvent.filter(Column("layer") == 0).order(Column("start")).fetchOne(db)?.start
        }
    }

    /// What ran in the background (sound, microphone) overlapping `[from, to)`.
    public func background(from: Date, to: Date) throws -> [ActivityEvent] {
        try db.read { db in
            try Self.overlapping(from, to).filter(Column("layer") > 0).fetchAll(db)
        }
    }

    /// Records that these apps were playing sound or using the microphone
    /// at `now`. Works like `heartbeat`, one running record per app and layer.
    public func backgroundHeartbeat(_ active: [(bundleID: String, appName: String, layer: Layer)],
                                    categories: [String: String] = [:],
                                    at now: Date, pulse: TimeInterval = 15) throws {
        guard !active.isEmpty else { return }
        try writeQuietly { db in
            for item in active where item.layer != .front {
                if var last = try ActivityEvent
                    .filter(Self.own && Column("layer") == item.layer.rawValue && Column("bundleID") == item.bundleID)
                    .order(Column("id").desc).fetchOne(db),
                   now >= last.end, now.timeIntervalSince(last.end) <= pulse {
                    last.end = now
                    try last.update(db)
                } else {
                    var event = ActivityEvent(sample: Sample(bundleID: item.bundleID, appName: item.appName,
                                                             category: categories[item.bundleID]), start: now, end: now)
                    event.layer = item.layer.rawValue
                    try event.insert(db)
                }
            }
        }
    }

    /// Stores ready-made events, e.g. demo data.
    public func insert(_ events: [ActivityEvent]) throws {
        try db.write { db in
            for var event in events { try event.insert(db) }
        }
    }

    /// Deletes one event. For an event of this Mac, its day is remembered so
    /// that the next sync rewrites that day's file.
    public func deleteEvent(id: Int64, calendar: Calendar = .current) throws {
        try deleteEvents(ids: [id], calendar: calendar)
    }

    public func deleteEvents(ids: [Int64], calendar: Calendar = .current) throws {
        try db.write { db in
            let events = try ActivityEvent.fetchAll(db, keys: ids)
            try Self.markDirty(db, days: Set(events.filter(\.isLocal).map { SyncEngine.dayKey($0.start, calendar: calendar) }))
            _ = try ActivityEvent.deleteAll(db, keys: ids)
        }
    }

    /// Remembers days whose file the next sync has to write again.
    static func markDirty(_ db: Database, days: Set<String>) throws {
        guard !days.isEmpty else { return }
        let known = Set((try meta(db, "dirtyDays") ?? "").split(separator: ",").map(String.init))
        try setMeta(db, "dirtyDays", known.union(days).sorted().joined(separator: ","))
    }

    public func eventCount() throws -> Int {
        try db.read { db in try ActivityEvent.filter(Column("layer") == 0).fetchCount(db) }
    }

    // MARK: Tags and rules

    public func tags() throws -> [Tag] {
        try db.read { db in try Tag.order(Column("sortOrder"), Column("id")).fetchAll(db) }
    }

    public func rules() throws -> [Rule] {
        try db.read { db in try Rule.order(Column("id")).fetchAll(db) }
    }

    public func setTagEnabled(id: Int64, enabled: Bool) throws {
        try db.write { db in
            guard var tag = try Tag.fetchOne(db, key: id) else { return }
            tag.enabled = enabled
            try tag.update(db)
            try Self.touchTagging(db)
        }
    }

    /// Creates a custom tag, optionally with one rule. Custom tags sort before
    /// presets so that a specific tag wins over a generic one.
    @discardableResult
    public func addTag(name: String, colorIndex: Int,
                       rule: (field: RuleField, op: RuleOp, value: String)? = nil) throws -> Tag {
        try db.write { db in
            let minOrder = try Int.fetchOne(db, sql: "SELECT MIN(sortOrder) FROM tag") ?? 0
            var tag = Tag(name: name, colorIndex: colorIndex, sortOrder: min(minOrder, 0) - 1)
            tag.uid = UUID().uuidString.lowercased()
            try tag.insert(db)
            if let rule, let tagID = tag.id, !rule.value.trimmingCharacters(in: .whitespaces).isEmpty {
                var record = Rule(tagID: tagID, field: rule.field, op: rule.op,
                                  value: rule.value.trimmingCharacters(in: .whitespaces))
                try record.insert(db)
            }
            try Self.touchTagging(db)
            return tag
        }
    }

    /// Names the tag in one language. An empty name, or a preset's own
    /// name, removes that language's name. A custom tag named in only one
    /// language takes the name as its name in every language.
    public func renameTag(id: Int64, to name: String, language: String, presetName: String? = nil) throws {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        try db.write { db in
            guard var tag = try Tag.fetchOne(db, key: id) else { return }
            var names = tag.names ?? [:]
            if trimmed.isEmpty || trimmed == presetName {
                names[language] = nil
            } else if !tag.isPreset, names.keys.allSatisfy({ $0 == language }) {
                tag.name = trimmed
                names[language] = nil
            } else {
                names[language] = trimmed
            }
            tag.names = names.isEmpty ? nil : names
            try tag.update(db)
            try Self.touchTagging(db)
        }
    }

    /// Makes the apps and sites that carry a tag match the given ones: a rule
    /// per app (by bundle identifier) and per site (the address contains it).
    /// Rules of other kinds are left alone.
    public func setSources(tagID: Int64, apps: Set<String>, sites: Set<String>) throws {
        try db.write { db in
            var apps = apps, sites = Set(sites.map { $0.lowercased() })
            for rule in try Rule.filter(Column("tagID") == tagID).fetchAll(db) where rule.also == nil {
                if rule.field == .app, rule.op == .equals {
                    if apps.remove(rule.value) == nil { try rule.delete(db) }
                } else if rule.field == .url, rule.op == .contains {
                    if sites.remove(rule.value.lowercased()) == nil { try rule.delete(db) }
                }
            }
            for app in apps.sorted() where !app.isEmpty {
                var rule = Rule(tagID: tagID, field: .app, op: .equals, value: app)
                try rule.insert(db)
            }
            for site in sites.sorted() where !site.isEmpty {
                var rule = Rule(tagID: tagID, field: .url, op: .contains, value: site)
                try rule.insert(db)
            }
            try Self.touchTagging(db)
        }
    }

    public func deleteTag(id: Int64) throws {
        try db.write { db in
            _ = try Tag.deleteOne(db, key: id)
            try Self.touchTagging(db)
        }
    }

    @discardableResult
    public func addRule(tagID: Int64, field: RuleField, op: RuleOp, value: String) throws -> Rule? {
        try saveRule(tagID: tagID, conditions: [RuleCondition(field: field, op: op, value: value)])
    }

    /// Adds a rule, or replaces the conditions and tag of rule `id`.
    /// Conditions without a value are left out.
    @discardableResult
    public func saveRule(id: Int64? = nil, tagID: Int64, conditions: [RuleCondition]) throws -> Rule? {
        let conditions = conditions.compactMap { condition -> RuleCondition? in
            let trimmed = condition.value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : RuleCondition(field: condition.field, op: condition.op, value: trimmed)
        }
        guard !conditions.isEmpty else { return nil }
        return try db.write { db in
            var rule = Rule(id: id, tagID: tagID, conditions: conditions)
            try rule.save(db)
            try Self.touchTagging(db)
            return rule
        }
    }

    public func setTagColor(id: Int64, colorIndex: Int) throws {
        try db.write { db in
            guard var tag = try Tag.fetchOne(db, key: id) else { return }
            tag.colorIndex = colorIndex
            try tag.update(db)
            try Self.touchTagging(db)
        }
    }

    public func deleteRule(id: Int64) throws {
        try db.write { db in
            _ = try Rule.deleteOne(db, key: id)
            try Self.touchTagging(db)
        }
    }

    /// Moves a tag up (negative `delta`) or down in priority. When several
    /// tags match an event, the one listed first is its primary tag.
    public func moveTag(id: Int64, by delta: Int) throws {
        try db.write { db in
            var tags = try Tag.order(Column("sortOrder"), Column("id")).fetchAll(db)
            guard let index = tags.firstIndex(where: { $0.id == id }) else { return }
            let target = min(max(index + delta, 0), tags.count - 1)
            guard target != index else { return }
            let moved = tags.remove(at: index)
            tags.insert(moved, at: target)
            for (order, var tag) in tags.enumerated() where tag.sortOrder != order {
                tag.sortOrder = order
                try tag.update(db)
            }
            try Self.touchTagging(db)
        }
    }

    public func setTagRole(id: Int64, role: TagRole) throws {
        try db.write { db in
            guard var tag = try Tag.fetchOne(db, key: id) else { return }
            tag.role = role
            try tag.update(db)
            try Self.touchTagging(db)
        }
    }

    // MARK: Sessions

    /// Every session, of this Mac and the others, oldest first.
    public func sessions() throws -> [FocusSession] {
        try db.read { db in try FocusSession.order(Column("start")).fetchAll(db) }
    }

    /// The session running on this Mac, if any.
    public func runningSession() throws -> FocusSession? {
        try db.read { db in
            try FocusSession.filter(Column("device") == "" && Column("end") == nil).order(Column("start").desc).fetchOne(db)
        }
    }

    /// Starts a session on this Mac, ending one that is still running.
    @discardableResult
    public func startSession(tagID: Int64, targetMinutes: Int? = nil, at now: Date = Date()) throws -> FocusSession {
        try db.write { db in
            try db.execute(sql: "UPDATE session SET end = ? WHERE device = '' AND end IS NULL", arguments: [now])
            var session = FocusSession(tagID: tagID, start: now, targetMinutes: targetMinutes)
            try session.insert(db)
            return session
        }
    }

    /// Ends the running session. Returns it, or nil if none was running.
    @discardableResult
    public func endSession(at now: Date = Date()) throws -> FocusSession? {
        try db.write { db in
            guard var session = try FocusSession.filter(Column("device") == "" && Column("end") == nil)
                .order(Column("start").desc).fetchOne(db) else { return nil }
            session.end = max(now, session.start)
            try session.update(db)
            return session
        }
    }

    /// Adds a session after the fact: what was done on this Mac between
    /// `from` and `to` counts as the tag. Records that reach across either end
    /// are cut there, and sessions already in that time make room.
    @discardableResult
    public func addSession(tagID: Int64, from: Date, to: Date) throws -> FocusSession? {
        guard from < to else { return nil }
        return try db.write { db in
            for moment in [from, to] { try Self.cut(db, at: moment) }
            for var other in try FocusSession.filter(Column("device") == "").fetchAll(db) {
                let end = other.end ?? .distantFuture
                guard other.start < to, end > from else { continue }
                if other.start >= from, end <= to {
                    try other.delete(db)
                } else if other.start < from, end > to {
                    // The new session sits in the middle: the rest carries on after it.
                    var rest = FocusSession(tagID: other.tagID, start: to, end: other.end)
                    if other.end == nil, let target = other.target {
                        rest.targetMinutes = max(1, Int(((target - to.timeIntervalSince(other.start)) / 60).rounded(.up)))
                    }
                    other.end = from
                    try other.update(db)
                    try rest.insert(db)
                } else if other.start < from {
                    other.end = from
                    try other.update(db)
                } else {
                    other.start = to
                    try other.update(db)
                }
            }
            var session = FocusSession(tagID: tagID, start: from, end: to)
            try session.insert(db)
            return session
        }
    }

    /// Sets when a session of this Mac ended; nil lets it run again. Fails
    /// when another session is running, since only one can.
    @discardableResult
    public func setSessionEnd(id: Int64, to end: Date?) throws -> Bool {
        try db.write { db in
            guard var session = try FocusSession.fetchOne(db, key: id), session.device.isEmpty else { return false }
            if end == nil, try FocusSession.filter(Column("device") == "" && Column("end") == nil && Column("id") != id)
                .fetchCount(db) > 0 { return false }
            session.end = end.map { max($0, session.start) }
            try session.update(db)
            return true
        }
    }

    /// Makes one session of two: the first runs until the second ended (or
    /// still runs, if the second does), and the second is removed.
    @discardableResult
    public func joinSessions(_ first: Int64, _ second: Int64) throws -> Bool {
        try db.write { db in
            guard var a = try FocusSession.fetchOne(db, key: first),
                  let b = try FocusSession.fetchOne(db, key: second),
                  a.device.isEmpty, b.device.isEmpty, b.start >= a.start else { return false }
            a.end = b.end
            try FocusSession.deleteOne(db, key: second)
            try a.update(db)
            return true
        }
    }

    /// Removes a session; the records in it go back to their own tags.
    public func deleteSession(id: Int64) throws {
        _ = try db.write { db in try FocusSession.deleteOne(db, key: id) }
    }

    /// Replaces what is known about another Mac's sessions.
    func replaceRemoteSessions(device: String, with sessions: [FocusSession]) throws {
        try writeQuietly { db in
            try db.execute(sql: "DELETE FROM session WHERE device = ?", arguments: [device])
            for var session in sessions {
                session.id = nil
                session.device = device
                try session.insert(db)
            }
        }
    }

    // MARK: Goals

    public func goals() throws -> [Goal] {
        try db.read { db in try Goal.order(Column("id")).fetchAll(db) }
    }

    /// Sets the goal of a tag, replacing any it had.
    public func setGoal(tagID: Int64, kind: Goal.Kind, minutes: Int, period: Goal.Period = .day) throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM goal WHERE tagID = ?", arguments: [tagID])
            var goal = Goal(tagID: tagID, kind: kind, minutes: max(1, minutes), period: period)
            try goal.insert(db)
            try Self.touchTagging(db)
        }
    }

    public func removeGoal(tagID: Int64) throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM goal WHERE tagID = ?", arguments: [tagID])
            try Self.touchTagging(db)
        }
    }

    public func tagger() throws -> Tagger {
        Tagger(tags: try tags(), rules: try rules(), manual: try manualTags(), sessions: try sessions())
    }

    // MARK: Manual tags

    public func manualTags() throws -> [ManualTag] {
        try db.read { db in try ManualTag.fetchAll(db) }
    }

    /// Adds `tagID` to one event by hand, or (with `removed`) hides a tag
    /// that a rule applied to it.
    public func setManualTag(eventID: Int64, tagID: Int64, removed: Bool = false) throws {
        try db.write { db in try ManualTag(eventID: eventID, tagID: tagID, removed: removed).save(db) }
    }

    /// Forgets a manual change, so the rules decide again.
    public func clearManualTag(eventID: Int64, tagID: Int64) throws {
        _ = try db.write { db in
            try ManualTag.deleteOne(db, key: ["eventID": eventID, "tagID": tagID])
        }
    }

    /// Removes every event, including those brought in from other Macs. With
    /// sync on, this Mac's files are emptied and the others are read again.
    public func deleteAllEvents() throws {
        try db.write { db in
            _ = try ActivityEvent.deleteAll(db)
            try db.execute(sql: "DELETE FROM syncState")
            try Self.setMeta(db, "fullExport", "1")
        }
    }

    // MARK: Sync support

    static func meta(_ db: Database, _ key: String) throws -> String? {
        try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key])
    }

    static func setMeta(_ db: Database, _ key: String, _ value: String?) throws {
        if let value {
            try db.execute(sql: "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                           arguments: [key, value])
        } else {
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [key])
        }
    }

    static func touchTagging(_ db: Database) throws {
        try setMeta(db, "taggingUpdated", String(Date().timeIntervalSince1970))
    }

    func meta(_ key: String) throws -> String? {
        try db.read { db in try Self.meta(db, key) }
    }

    func setMeta(_ key: String, _ value: String?) throws {
        try db.write { db in try Self.setMeta(db, key, value) }
    }

    /// Events recorded on this Mac that start inside `[from, to)`.
    func localEvents(startingFrom from: Date, to: Date) throws -> [ActivityEvent] {
        try db.read { db in
            try ActivityEvent
                .filter(Self.own && Column("start") >= from && Column("start") < to)
                .order(Column("start"))
                .fetchAll(db)
        }
    }

    func firstLocalStart() throws -> Date? {
        try db.read { db in
            try ActivityEvent.filter(Self.own).order(Column("start")).fetchOne(db)?.start
        }
    }

    /// Replaces what is stored for one day of another Mac. `events == nil`
    /// means the day file is gone.
    func replaceRemote(device: String, day: String, stamp: String?,
                       with events: [(event: ActivityEvent, marks: [(tagID: Int64, removed: Bool)])]?) throws {
        try writeQuietly { db in
            try db.execute(sql: "DELETE FROM event WHERE device = ? AND syncDay = ?", arguments: [device, day])
            for (event, marks) in events ?? [] {
                var event = event
                event.id = nil
                event.device = device
                event.syncDay = day
                try event.insert(db)
                guard let id = event.id else { continue }
                for mark in marks { try ManualTag(eventID: id, tagID: mark.tagID, removed: mark.removed).save(db) }
            }
            if let stamp, events != nil {
                try db.execute(sql: "INSERT INTO syncState (device, day, stamp) VALUES (?, ?, ?) ON CONFLICT(device, day) DO UPDATE SET stamp = excluded.stamp",
                               arguments: [device, day, stamp])
            } else {
                try db.execute(sql: "DELETE FROM syncState WHERE device = ? AND day = ?", arguments: [device, day])
            }
        }
    }

    func syncStamps(device: String) throws -> [String: String] {
        try db.read { db in
            var stamps: [String: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT day, stamp FROM syncState WHERE device = ?", arguments: [device]) {
                stamps[row["day"]] = row["stamp"]
            }
            return stamps
        }
    }

    func saveDevice(_ device: SyncedDevice) throws {
        try db.write { db in
            var device = device
            // The name given here survives whatever the other Mac reports.
            device.alias = try SyncedDevice.fetchOne(db, key: device.id)?.alias
            try device.save(db)
        }
    }

    /// Names another Mac on this Mac only. An empty name goes back to the
    /// name that Mac gave itself.
    public func renameDevice(id: String, to alias: String) throws {
        try db.write { db in
            guard var device = try SyncedDevice.fetchOne(db, key: id) else { return }
            let trimmed = alias.trimmingCharacters(in: .whitespaces)
            device.alias = trimmed.isEmpty || trimmed == device.name ? nil : trimmed
            try device.update(db)
        }
    }

    /// Other Macs whose records are in this database.
    public func devices() throws -> [SyncedDevice] {
        try db.read { db in try SyncedDevice.order(Column("name")).fetchAll(db) }
    }

    /// Forgets everything that came from other Macs. Their files in the
    /// sync folder are not touched.
    public func removeRemoteData() throws {
        try writeQuietly { db in
            try db.execute(sql: "DELETE FROM event WHERE device <> ''")
            try db.execute(sql: "DELETE FROM session WHERE device <> ''")
            try db.execute(sql: "DELETE FROM syncState")
            _ = try SyncedDevice.deleteAll(db)
        }
    }

    public func taggingSnapshot() throws -> TaggingSnapshot? {
        try db.read { db in
            guard let raw = try Self.meta(db, "taggingUpdated"), let seconds = Double(raw) else { return nil }
            let rules = Dictionary(grouping: try Rule.order(Column("id")).fetchAll(db), by: \.tagID)
            let goals = Dictionary(uniqueKeysWithValues: try Goal.fetchAll(db).map { ($0.tagID, $0) })
            func goal(of tag: Tag, _ period: Goal.Period) -> TaggingSnapshot.GoalEntry? {
                goals[tag.id ?? 0].flatMap { $0.period == period ? .init(kind: $0.kind, minutes: $0.minutes) : nil }
            }
            let tags = try Tag.order(Column("sortOrder"), Column("id")).fetchAll(db).map { tag in
                TaggingSnapshot.TagEntry(key: tag.key, name: tag.name, colorIndex: tag.colorIndex, enabled: tag.enabled,
                                         sortOrder: tag.sortOrder,
                                         rules: (rules[tag.id ?? 0] ?? []).filter { $0.also == nil }
                                             .map { .init(field: $0.field, op: $0.op, value: $0.value) },
                                         role: tag.role,
                                         goal: goal(of: tag, .day),
                                         names: tag.names,
                                         combined: (rules[tag.id ?? 0] ?? []).filter { $0.also != nil }.map { rule in
                                             .init(conditions: rule.conditions.map { .init(field: $0.field, op: $0.op, value: $0.value) })
                                         },
                                         weekGoal: goal(of: tag, .week), uid: tag.uid)
            }
            let projects = try ProjectInfo.order(Column("id")).fetchAll(db)
                .map { TaggingSnapshot.ProjectEntry(id: $0.id, name: $0.name, into: $0.into) }
            let sites = Dictionary(uniqueKeysWithValues: try ProjectSite.fetchAll(db).map { ($0.host, $0.project) })
            return TaggingSnapshot(updated: Date(timeIntervalSince1970: seconds), tags: tags,
                                   format: TaggingSnapshot.currentFormat, projects: projects, projectSites: sites)
        }
    }

    /// Makes tags and rules match `snapshot`. Existing tags are updated in
    /// place (presets by key, custom tags by name) so that tags put on
    /// single records by hand stay attached.
    public func applyTagging(_ snapshot: TaggingSnapshot) throws {
        try writeQuietly { db in
            // A Mac on an older version says nothing about combined rules,
            // weekly goals and projects; what is here stays.
            let isComplete = (snapshot.format ?? 1) >= 2
            var remaining = try Tag.fetchAll(db)
            var isNewSet = false
            for entry in snapshot.tags {
                let index = entry.key != nil
                    ? remaining.firstIndex { $0.key == entry.key }
                    : remaining.firstIndex { $0.uid != nil && $0.uid == entry.uid }
                        ?? remaining.firstIndex { $0.key == nil && $0.name == entry.name }
                if index == nil { isNewSet = true }
                var tag = index.map { remaining.remove(at: $0) }
                    ?? Tag(key: entry.key, name: entry.name, colorIndex: entry.colorIndex, sortOrder: entry.sortOrder)
                tag.name = entry.name
                tag.colorIndex = entry.colorIndex
                tag.enabled = entry.enabled
                tag.sortOrder = entry.sortOrder
                if let role = entry.role { tag.role = role }
                if let uid = entry.uid ?? tag.uid, uid != tag.uid { tag.uid = uid }
                // A Mac on an older version sends no names; keep what is here.
                if let names = entry.names { tag.names = names.isEmpty ? nil : names }
                try tag.save(db)
                guard let tagID = tag.id else { continue }
                if isComplete || entry.goal != nil {
                    try db.execute(sql: "DELETE FROM goal WHERE tagID = ?", arguments: [tagID])
                } else {
                    try db.execute(sql: "DELETE FROM goal WHERE tagID = ? AND period = 'day'", arguments: [tagID])
                }
                if let goal = entry.goal ?? entry.weekGoal {
                    var record = Goal(tagID: tagID, kind: goal.kind, minutes: goal.minutes,
                                      period: entry.goal == nil ? .week : .day)
                    try record.insert(db)
                }
                try db.execute(sql: "DELETE FROM rule WHERE tagID = ?" + (isComplete ? "" : " AND also IS NULL"), arguments: [tagID])
                for combined in entry.combined ?? [] where !combined.conditions.isEmpty {
                    var record = Rule(tagID: tagID, conditions: combined.conditions.map {
                        RuleCondition(field: $0.field, op: $0.op, value: $0.value)
                    })
                    try record.insert(db)
                }
                for rule in entry.rules {
                    var record = Rule(tagID: tagID, field: rule.field, op: rule.op, value: rule.value)
                    try record.insert(db)
                }
            }
            for tag in remaining { try tag.delete(db) }
            // Records of other Macs name tags that may only now exist here.
            if isNewSet { try db.execute(sql: "DELETE FROM syncState") }
            if isComplete {
                _ = try ProjectInfo.deleteAll(db)
                for entry in snapshot.projects ?? [] {
                    try ProjectInfo(id: entry.id, name: entry.name, into: entry.into).insert(db)
                }
                _ = try ProjectSite.deleteAll(db)
                for (host, project) in snapshot.projectSites ?? [:] { try ProjectSite(host: host, project: project).insert(db) }
            }
            try Self.setMeta(db, "taggingUpdated", String(snapshot.updated.timeIntervalSince1970))
        }
    }

    private func seedPresetsIfNeeded() throws {
        try db.write { db in
            guard try Tag.fetchCount(db) == 0 else { return }
            for (index, preset) in Presets.all.enumerated() {
                var tag = Tag(key: preset.key, name: preset.name,
                              colorIndex: preset.colorIndex, sortOrder: index)
                try tag.insert(db)
                guard let tagID = tag.id else { continue }
                for r in preset.rules + preset.added {
                    var rule = Rule(tagID: tagID, field: r.0, op: r.1, value: r.2)
                    try rule.insert(db)
                }
            }
            try Self.setMeta(db, "presetsVersion", String(Presets.version))
        }
    }

    /// Gives a database created by an earlier version the preset rules that
    /// have been added since. Runs once per version.
    private func addNewPresetRules() throws {
        try db.write { db in
            let have = Int(try Self.meta(db, "presetsVersion") ?? "") ?? 1
            guard have < Presets.version else { return }
            var changed = false
            for preset in Presets.all {
                guard let tag = try Tag.filter(Column("key") == preset.key).fetchOne(db), let tagID = tag.id else { continue }
                let existing = Set(try Rule.filter(Column("tagID") == tagID).fetchAll(db)
                    .map { "\($0.field.rawValue)|\($0.value.lowercased())" })
                for r in preset.added where !existing.contains("\(r.0.rawValue)|\(r.2.lowercased())") {
                    var rule = Rule(tagID: tagID, field: r.0, op: r.1, value: r.2)
                    try rule.insert(db)
                    changed = true
                }
            }
            try Self.setMeta(db, "presetsVersion", String(Presets.version))
            // Publish the additions to other Macs only if this Mac already shares its tagging.
            if changed, try Self.meta(db, "taggingUpdated") != nil { try Self.touchTagging(db) }
        }
    }
}
