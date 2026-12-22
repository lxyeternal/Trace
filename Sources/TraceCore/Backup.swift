import Foundation
import GRDB

public enum BackupError: Error, Equatable {
    /// The file is not a Trace database.
    case notTrace
    /// The file was written by a newer version than this one.
    case newer
}

/// Whole copies of the database: records, tags, rules, goals and sessions.
extension EventStore {
    /// Writes a copy to `url`, replacing a file that is there. Safe while
    /// recording goes on.
    public func backup(to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Complete under another name first: a copy cut short must not take
        // the place of a good one.
        let part = url.appendingPathExtension("part")
        try? fm.removeItem(at: part)
        defer { try? fm.removeItem(at: part) }
        do {
            let copy = try DatabaseQueue(path: part.path)
            try db.backup(to: copy)
            try copy.close()
        }
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try fm.moveItem(at: part, to: url)
    }

    /// Says how much a backup holds, or fails if it cannot be used.
    public static func inspectBackup(at url: URL) throws -> (records: Int, first: Date?, last: Date?) {
        var configuration = Configuration()
        configuration.readonly = true
        guard let copy = try? DatabaseQueue(path: url.path, configuration: configuration) else { throw BackupError.notTrace }
        return try copy.read { db in
            try check(db)
            let row = try Row.fetchOne(db, sql: "SELECT COUNT(*) AS n, MIN(start) AS first, MAX(\"end\") AS last FROM event WHERE layer = 0")
            return (row?["n"] ?? 0, row?["first"], row?["last"])
        }
    }

    private static func check(_ db: Database) throws {
        guard (try? db.tableExists("event")) == true, try db.tableExists("tag"), try db.tableExists("grdb_migrations"),
              try db.columns(in: "event").contains(where: { $0.name == "layer" }) else { throw BackupError.notTrace }
        let known = Set(migrator.migrations)
        let applied = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
        guard applied.allSatisfy(known.contains) else { throw BackupError.newer }
    }

    /// Replaces everything in this database with the backup at `url`. With
    /// sync on, all of this Mac's files are written again and the others' are
    /// read again.
    public func restore(from url: URL) throws {
        _ = try Self.inspectBackup(at: url)
        var configuration = Configuration()
        configuration.readonly = true
        let copy = try DatabaseQueue(path: url.path, configuration: configuration)
        try db.write { db in try Self.removeChangeLog(db) }
        // Whatever happens next, edits can be undone again afterwards.
        defer { try? db.write { db in try Self.installChangeLog(db) } }
        try copy.backup(to: db)
        try migrate()
        try db.write { db in
            try db.execute(sql: "DELETE FROM syncState")
            try Self.setMeta(db, "fullExport", "1")
        }
    }
}
