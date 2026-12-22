import Foundation
import GRDB

/// One change the user made, in a form that can be taken back: the
/// statements that restore what was there before.
public struct StoreChange: Sendable {
    fileprivate let statements: [String]
    fileprivate let tables: Set<String>
    fileprivate let starts: [Date]
    /// How far the records reached when the change was made.
    fileprivate let reach: Date?
}

/// Undo for everything the user edits.
///
/// Triggers on the edited tables write down, for each row that changes, the
/// statement that would put it back (see sqlite.org/undoredo.html). They are
/// temporary, so they exist only for this connection, and they do nothing
/// unless a change is being recorded. That way every kind of edit can be
/// undone, including what a deleted tag takes along with it.
extension EventStore {
    private static let watched = ["event", "eventTag", "tag", "rule", "goal", "session", "project", "projectSite"]
    /// Tables that are shared with the other Macs through `tagging.json`.
    private static let tagging: Set<String> = ["tag", "rule", "goal", "project", "projectSite"]

    static func installChangeLog(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TEMP TABLE IF NOT EXISTS changeState (active INTEGER NOT NULL);
            CREATE TEMP TABLE IF NOT EXISTS changeLog (seq INTEGER PRIMARY KEY, tbl TEXT NOT NULL, start DATETIME, sql TEXT NOT NULL);
            DELETE FROM changeState;
            INSERT INTO changeState VALUES (0);
            """)
        for table in watched {
            let columns = try db.columns(in: table).map(\.name)
            let keys = try db.primaryKey(table).columns
            func quoted(_ name: String) -> String { "\"\(name)\"" }
            func match(_ row: String) -> String {
                keys.map { "'\(quoted($0)) = ' || quote(\(row).\(quoted($0)))" }.joined(separator: " || ' AND ' || ")
            }
            /// When the changed record started, if it is one of this Mac's.
            func start(_ row: String) -> String {
                switch table {
                case "event": return "CASE WHEN \(row).device = '' THEN \(row).start END"
                case "eventTag": return "(SELECT start FROM main.event WHERE id = \(row).eventID AND device = '')"
                default: return "NULL"
                }
            }
            let names = columns.map(quoted).joined(separator: ", ")
            let values = columns.map { "quote(old.\(quoted($0)))" }.joined(separator: " || ', ' || ")
            let sets = columns.map { "'\(quoted($0)) = ' || quote(old.\(quoted($0)))" }.joined(separator: " || ', ' || ")
            func trigger(_ event: String, _ row: String, _ sql: String) -> String {
                """
                DROP TRIGGER IF EXISTS temp.change_\(table)_\(event);
                CREATE TEMP TRIGGER change_\(table)_\(event) AFTER \(event) ON main.\(quoted(table))
                WHEN (SELECT active FROM changeState) = 1
                BEGIN
                  INSERT INTO changeLog (tbl, start, sql) VALUES ('\(table)', \(start(row)), \(sql));
                END;
                """
            }
            try db.execute(sql: trigger("INSERT", "new", "'DELETE FROM \(quoted(table)) WHERE ' || \(match("new"))"))
            try db.execute(sql: trigger("UPDATE", "old", "'UPDATE \(quoted(table)) SET ' || \(sets) || ' WHERE ' || \(match("new"))"))
            try db.execute(sql: trigger("DELETE", "old", "'INSERT INTO \(quoted(table)) (\(names)) VALUES (' || \(values) || ')'"))
        }
    }

    static func removeChangeLog(_ db: Database) throws {
        for table in watched {
            for event in ["INSERT", "UPDATE", "DELETE"] { try db.execute(sql: "DROP TRIGGER IF EXISTS temp.change_\(table)_\(event)") }
        }
    }

    /// For writes that are not the user's: recording and syncing go on while
    /// a change is being made, and must not become part of it.
    func writeQuietly<T>(_ work: (Database) throws -> T) throws -> T {
        try db.write { db in
            guard isRecordingChange else { return try work(db) }
            try db.execute(sql: "UPDATE changeState SET active = 0")
            defer { try? db.execute(sql: "UPDATE changeState SET active = 1") }
            return try work(db)
        }
    }

    /// Runs `work`, which edits through this store, and returns what it takes
    /// to undo it; nil when nothing changed. If `work` fails half way, what it
    /// had done is taken back.
    @discardableResult
    public func recordingChange(calendar: Calendar = .current, _ work: () throws -> Void) throws -> StoreChange? {
        try db.write { db in
            isRecordingChange = true
            try db.execute(sql: "DELETE FROM changeLog; UPDATE changeState SET active = 1")
        }
        let outcome = Result { try work() }
        let change = try db.write { db in
            isRecordingChange = false
            return try Self.collect(db, calendar: calendar)
        }
        if case .failure(let error) = outcome {
            if let change { try revert(change, calendar: calendar) }
            throw error
        }
        return change
    }

    /// Takes a change back. Returns what it takes to make it again.
    @discardableResult
    public func revert(_ change: StoreChange, calendar: Calendar = .current) throws -> StoreChange? {
        try db.write { db in
            // Rows come back in no particular order: a rule may return
            // before the tag it belongs to.
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON; DELETE FROM changeLog; UPDATE changeState SET active = 1")
            let latest = try Self.latest(db)
            for statement in change.statements { try db.execute(sql: statement) }
            // Recording has gone on since. If the record it went on with was
            // part of the change, what came before takes over its time.
            if let latest, let reach = change.reach, latest.end > reach, var last = try Self.latest(db), last.end < latest.end,
               last.bundleID == latest.bundleID, last.title == latest.title, last.path == latest.path, last.url == latest.url {
                last.end = latest.end
                try last.update(db)
            }
            return try Self.collect(db, calendar: calendar)
        }
    }

    private static func latest(_ db: Database) throws -> ActivityEvent? {
        try ActivityEvent.filter(Column("device") == "" && Column("layer") == 0)
            .order(Column("start").desc, Column("id").desc).fetchOne(db)
    }

    private static func collect(_ db: Database, calendar: Calendar) throws -> StoreChange? {
        try db.execute(sql: "UPDATE changeState SET active = 0")
        let rows = try Row.fetchAll(db, sql: "SELECT tbl, start, sql FROM changeLog ORDER BY seq DESC")
        try db.execute(sql: "DELETE FROM changeLog")
        guard !rows.isEmpty else { return nil }
        let change = StoreChange(statements: rows.map { $0["sql"] }, tables: Set(rows.map { $0["tbl"] as String }),
                                 starts: rows.compactMap { $0["start"] as Date? }, reach: try latest(db)?.end)
        // The other Macs hear of it at the next sync.
        try markDirty(db, days: Set(change.starts.map { SyncEngine.dayKey($0, calendar: calendar) }))
        if !change.tables.isDisjoint(with: tagging) { try touchTagging(db) }
        return change
    }
}
