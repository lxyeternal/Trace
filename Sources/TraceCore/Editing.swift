import Foundation
import GRDB

/// Corrections to what was recorded. Only this Mac's own records of what was
/// in front can be edited: another Mac's come back as they were at the next
/// sync.
extension EventStore {
    private static var editable: SQLExpression { own && Column("layer") == 0 }

    /// Ends the record that runs across `moment` there and starts a second
    /// one with the rest. Tags put on it by hand stay on both parts.
    static func cut(_ db: Database, at moment: Date) throws {
        let across = try overlapping(moment, moment).filter(editable).fetchAll(db)
        for var event in across {
            guard let id = event.id else { continue }
            var tail = event
            tail.id = nil
            tail.start = moment
            event.end = moment
            try event.update(db)
            try tail.insert(db)
            try db.execute(sql: "INSERT INTO eventTag (eventID, tagID, removed) SELECT ?, tagID, removed FROM eventTag WHERE eventID = ?",
                           arguments: [tail.id, id])
        }
    }

    /// Splits one record in two at `moment`.
    public func splitEvent(id: Int64, at moment: Date) throws {
        try db.write { db in
            guard let event = try ActivityEvent.fetchOne(db, key: id), event.isLocal, event.layer == 0,
                  event.start < moment, moment < event.end else { return }
            try Self.cut(db, at: moment)
        }
    }

    /// Moves the start and end of a record. Other records in its new time
    /// make room, so that no moment is counted twice.
    public func setEventTime(id: Int64, start: Date, end: Date) throws {
        guard start < end else { return }
        try db.write { db in
            guard var event = try ActivityEvent.fetchOne(db, key: id), event.isLocal, event.layer == 0 else { return }
            // Out of the way first, or the cuts would go through it as well.
            let others = Self.editable && Column("id") != id
            for moment in [start, end] {
                for var other in try Self.overlapping(moment, moment).filter(others).fetchAll(db) {
                    guard let otherID = other.id else { continue }
                    var tail = other
                    tail.id = nil
                    tail.start = moment
                    other.end = moment
                    try other.update(db)
                    try tail.insert(db)
                    try db.execute(sql: "INSERT INTO eventTag (eventID, tagID, removed) SELECT ?, tagID, removed FROM eventTag WHERE eventID = ?",
                                   arguments: [tail.id, otherID])
                }
            }
            _ = try ActivityEvent.filter(others && Column("start") >= start && Column("end") <= end && Column("end") > Column("start")).deleteAll(db)
            event.start = start
            event.end = end
            try event.update(db)
        }
    }

    /// Makes one record of several that follow each other. It runs from the
    /// first start to the last end and takes after the longest of them.
    /// Fails when another record lies in between.
    @discardableResult
    public func mergeEvents(ids: [Int64]) throws -> Int64? {
        try db.write { db in
            let events = try ActivityEvent.fetchAll(db, keys: ids).filter { $0.isLocal && $0.layer == 0 }
            guard events.count > 1, var kept = events.max(by: { $0.duration < $1.duration }), let keptID = kept.id,
                  let start = events.map(\.start).min(), let end = events.map(\.end).max() else { return nil }
            let chosen = events.compactMap(\.id)
            let between = try Self.overlapping(start, end).filter(Self.editable && Column("end") > Column("start") && !chosen.contains(Column("id"))).fetchCount(db)
            guard between == 0 else { return nil }
            _ = try ActivityEvent.deleteAll(db, keys: chosen.filter { $0 != keptID })
            kept.start = start
            kept.end = end
            try kept.update(db)
            return keptID
        }
    }

    /// Makes `tagID` the tag of these records, instead of whatever tag was
    /// put on them by hand before.
    public func retagEvents(ids: [Int64], tagID: Int64) throws {
        try db.write { db in try Self.retag(db, ids: ids, tagID: tagID) }
    }

    private static func retag(_ db: Database, ids: [Int64], tagID: Int64) throws {
        for id in ids {
            try db.execute(sql: "DELETE FROM eventTag WHERE eventID = ? AND (removed = 0 OR tagID = ?)", arguments: [id, tagID])
            try ManualTag(eventID: id, tagID: tagID).insert(db)
        }
    }

    /// Forgets what was changed by hand on these records.
    public func clearManualTags(eventIDs ids: [Int64]) throws {
        try db.write { db in
            for id in ids { try db.execute(sql: "DELETE FROM eventTag WHERE eventID = ?", arguments: [id]) }
        }
    }

    /// Makes `tagID` the tag of everything recorded between two moments.
    /// Records that reach across either end are cut there.
    public func retag(from: Date, to: Date, tagID: Int64) throws {
        guard from < to else { return }
        try db.write { db in
            for moment in [from, to] { try Self.cut(db, at: moment) }
            let ids = try ActivityEvent.filter(Self.editable && Column("start") >= from && Column("end") <= to
                && Column("end") > Column("start")).fetchAll(db).compactMap(\.id)
            try Self.retag(db, ids: ids, tagID: tagID)
        }
    }

    /// Forgets everything this Mac recorded between two moments, sound and
    /// open apps included. Records that reach across either end keep the rest.
    public func erase(from: Date, to: Date) throws {
        guard from < to else { return }
        try db.write { db in
            for var event in try Self.overlapping(from, to).filter(Self.own).fetchAll(db) {
                guard let id = event.id else { continue }
                if event.end > to {
                    var tail = event
                    tail.id = nil
                    tail.start = to
                    try tail.insert(db)
                    try db.execute(sql: "INSERT INTO eventTag (eventID, tagID, removed) SELECT ?, tagID, removed FROM eventTag WHERE eventID = ?",
                                   arguments: [tail.id, id])
                }
                if event.start < from {
                    event.end = from
                    try event.update(db)
                } else {
                    try event.delete(db)
                }
            }
        }
    }

    // MARK: Time away

    /// The parts of a period in which nothing was in front on this Mac.
    public func gaps(from: Date, to: Date, atLeast shortest: TimeInterval = 1) throws -> [DateInterval] {
        try db.read { db in try Self.gaps(db, from: from, to: to, atLeast: shortest) }
    }

    private static func gaps(_ db: Database, from: Date, to: Date, atLeast shortest: TimeInterval) throws -> [DateInterval] {
        guard from < to else { return [] }
        var gaps: [DateInterval] = []
        var reach = from
        for event in try overlapping(from, to).filter(editable).fetchAll(db) {
            if event.start.timeIntervalSince(reach) >= shortest { gaps.append(DateInterval(start: reach, end: event.start)) }
            reach = max(reach, event.end)
        }
        if to.timeIntervalSince(reach) >= shortest { gaps.append(DateInterval(start: reach, end: to)) }
        return gaps
    }

    /// Writes down what was done away from the Mac. Only the parts in which
    /// nothing was recorded are filled, so time is never counted twice.
    /// Returns the new records.
    @discardableResult
    public func addOffline(from: Date, to: Date, title: String, tagID: Int64?) throws -> [ActivityEvent] {
        try db.write { db in
            try Self.gaps(db, from: from, to: to, atLeast: 1).map { gap in
                var event = ActivityEvent(sample: Sample(bundleID: ActivityEvent.offlineBundleID, appName: "Offline",
                                                         title: title.trimmingCharacters(in: .whitespacesAndNewlines)),
                                          start: gap.start, end: gap.end)
                try event.insert(db)
                if let id = event.id, let tagID { try ManualTag(eventID: id, tagID: tagID).insert(db) }
                return event
            }
        }
    }

    /// Changes the words of a record of time away.
    public func setOfflineTitle(id: Int64, title: String) throws {
        try db.write { db in
            guard var event = try ActivityEvent.fetchOne(db, key: id), event.isOffline, event.isLocal else { return }
            event.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            try event.update(db)
        }
    }

    // MARK: Projects

    public func projectInfos() throws -> [ProjectInfo] {
        try db.read { db in try ProjectInfo.fetchAll(db) }
    }

    public func projectSites() throws -> [ProjectSite] {
        try db.read { db in try ProjectSite.order(Column("host")).fetchAll(db) }
    }

    /// Names a project. An empty name goes back to the folder's.
    public func renameProject(id: String, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        try db.write { db in
            var info = try ProjectInfo.fetchOne(db, key: id) ?? ProjectInfo(id: id)
            info.name = trimmed.isEmpty ? nil : trimmed
            try Self.save(db, info)
            try Self.touchTagging(db)
        }
    }

    /// Counts one project as part of another; nil makes it stand alone again.
    public func mergeProject(id: String, into target: String?) throws {
        guard id != target else { return }
        try db.write { db in
            var info = try ProjectInfo.fetchOne(db, key: id) ?? ProjectInfo(id: id)
            info.into = target
            try Self.save(db, info)
            if let target {
                // The target stands alone, and whatever was part of this one moves along.
                if var other = try ProjectInfo.fetchOne(db, key: target), other.into != nil {
                    other.into = nil
                    try Self.save(db, other)
                }
                for var other in try ProjectInfo.filter(Column("into") == id).fetchAll(db) where other.id != target {
                    other.into = target
                    try Self.save(db, other)
                }
            }
            try Self.touchTagging(db)
        }
    }

    private static func save(_ db: Database, _ info: ProjectInfo) throws {
        if info.name == nil, info.into == nil { _ = try info.delete(db) } else { try info.save(db) }
    }

    /// Counts the pages of a site towards a project; nil stops that.
    public func setProject(_ project: String?, forSite host: String) throws {
        try db.write { db in
            if let project {
                try ProjectSite(host: host, project: project).save(db)
            } else {
                _ = try ProjectSite.deleteOne(db, key: host)
            }
            try Self.touchTagging(db)
        }
    }

    /// A project that has no folder, for sites alone.
    public func addProject(name: String) throws -> ProjectInfo? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let info = ProjectInfo(id: "own:" + UUID().uuidString.lowercased(), name: trimmed)
        try db.write { db in
            try info.insert(db)
            try Self.touchTagging(db)
        }
        return info
    }
}
