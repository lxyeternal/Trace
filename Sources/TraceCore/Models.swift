import Foundation
import GRDB

/// What the watcher sees at one instant: the frontmost app and its focused window.
public struct Sample: Equatable, Sendable {
    public var bundleID: String
    public var appName: String
    public var category: String?
    public var title: String
    public var path: String?
    public var url: String?

    public init(bundleID: String, appName: String, category: String? = nil,
                title: String = "", path: String? = nil, url: String? = nil) {
        self.bundleID = bundleID
        self.appName = appName
        self.category = category
        self.title = title
        self.path = path
        self.url = url
    }
}

/// One uninterrupted stay in the same app, window, document and page.
public struct ActivityEvent: Codable, Identifiable, Equatable, Sendable,
    FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var start: Date
    public var end: Date
    public var bundleID: String
    public var appName: String
    public var category: String?
    public var title: String
    public var path: String?
    public var url: String?
    /// Identifier of the Mac the event was recorded on; empty for this Mac.
    public var device: String = ""
    /// For events from another Mac: the day file they came from.
    public var syncDay: String?
    /// 0 for what was in front; see `Layer` for what ran in the background.
    public var layer: Int = 0

    public static let databaseTableName = "event"

    public var isLocal: Bool { device.isEmpty }

    /// Stands in for an app in records of time away from the Mac, which the
    /// user writes down afterwards: a meeting, reading on paper, lunch.
    public static let offlineBundleID = "dev.trace.offline"
    public var isOffline: Bool { bundleID == Self.offlineBundleID }

    public init(sample: Sample, start: Date, end: Date) {
        self.start = start
        self.end = end
        bundleID = sample.bundleID
        appName = sample.appName
        category = sample.category
        title = sample.title
        path = sample.path
        url = sample.url
    }

    /// What was in front during the event.
    public var sample: Sample {
        Sample(bundleID: bundleID, appName: appName, category: category, title: title, path: path, url: url)
    }

    /// Written out by hand: a report reads a hundred thousand records, and the
    /// generated decoding takes several times as long.
    public init(row: Row) {
        id = row["id"]
        start = row["start"]
        end = row["end"]
        bundleID = row["bundleID"]
        appName = row["appName"]
        category = row["category"]
        title = row["title"]
        path = row["path"]
        url = row["url"]
        device = row["device"]
        syncDay = row["syncDay"]
        layer = row["layer"]
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    public var host: String? {
        guard let url, let host = URL(string: url)?.host else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    func matches(_ s: Sample) -> Bool {
        bundleID == s.bundleID && title == s.title && path == s.path && url == s.url
    }
}

/// What an event records. Only `front` counts towards tracked time; the
/// others run alongside it.
public enum Layer: Int, Sendable, CaseIterable {
    /// The app and window in front.
    case front = 0
    /// An app playing sound, in front or not.
    case audio = 1
    /// An app using the microphone: a call or a meeting.
    case mic = 2
    /// An app with a window showing on screen, in front or beside it.
    case visible = 3
    /// An app that is open with no window showing: hidden, minimized, on
    /// another desktop or fully covered.
    case open = 4
}

/// How a tag counts when judging focus.
public enum TagRole: Int, Codable, Sendable, CaseIterable {
    case neutral = 0
    /// Work you want long uninterrupted stretches of.
    case focus = 1
    /// Time you would rather keep small.
    case distraction = 2

    /// The role a tag starts with.
    public static func initial(key: String?) -> TagRole {
        switch key {
        case nil, "dev", "study", "design", "office": return .focus
        case "fun", "games": return .distraction
        default: return .neutral
        }
    }
}

/// A stretch of time the user marked by hand: from start to stop, whatever
/// is in front counts as `tagID`. Optionally with a planned length.
public struct FocusSession: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var tagID: Int64
    public var start: Date
    /// Nil while the session is running.
    public var end: Date?
    /// Planned length in minutes; the session ends by itself when it is reached.
    public var targetMinutes: Int?
    /// The Mac the session was run on; empty for this Mac.
    public var device: String = ""

    public static let databaseTableName = "session"

    public init(id: Int64? = nil, tagID: Int64, start: Date, end: Date? = nil, targetMinutes: Int? = nil, device: String = "") {
        self.id = id
        self.tagID = tagID
        self.start = start
        self.end = end
        self.targetMinutes = targetMinutes
        self.device = device
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var isRunning: Bool { end == nil }
    public var target: TimeInterval? { targetMinutes.map { TimeInterval($0 * 60) } }

    /// Length so far, or in full once ended.
    public func duration(at now: Date = Date()) -> TimeInterval { max(0, (end ?? now).timeIntervalSince(start)) }

    /// Whether an event that started at `date` on `device` falls inside.
    public func contains(_ date: Date, device: String) -> Bool {
        device == self.device && date >= start && date < (end ?? .distantFuture)
    }
}

/// What happens to a running session after time away from the Mac.
public enum AbsenceRule {
    public enum Action: Equatable, Sendable {
        /// Too short to matter: the session runs on as if nothing happened.
        case ignore
        /// The time away is left out and the session goes on.
        case deduct
        /// The session ends at the moment the user left.
        case end
    }

    /// Shorter than this is a break, not an absence.
    public static let shortest: TimeInterval = 15 * 60
    /// From this long on, the session was forgotten.
    public static let longest: TimeInterval = 2 * 3600
    /// A Mac asleep this long was put away.
    public static let longestSleep: TimeInterval = 30 * 60

    public static func action(away: TimeInterval, asleep: TimeInterval = 0) -> Action {
        if away >= longest || asleep >= longestSleep { return .end }
        return away >= shortest ? .deduct : .ignore
    }
}

/// A target for a tag: at least, or at most, so many minutes a day or a week.
public struct Goal: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public enum Kind: String, Codable, Sendable, CaseIterable { case atLeast, atMost }
    public enum Period: String, Codable, Sendable, CaseIterable { case day, week }

    public var id: Int64?
    public var tagID: Int64
    public var kind: Kind
    public var minutes: Int
    public var period: Period

    public static let databaseTableName = "goal"

    public init(id: Int64? = nil, tagID: Int64, kind: Kind, minutes: Int, period: Period = .day) {
        self.period = period
        self.id = id
        self.tagID = tagID
        self.kind = kind
        self.minutes = minutes
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var seconds: TimeInterval { TimeInterval(minutes * 60) }

    /// Whether a day (or week) with `spent` seconds on the tag meets the goal.
    public func isMet(by spent: TimeInterval) -> Bool {
        kind == .atLeast ? spent >= seconds : spent <= seconds
    }

    /// Something about a goal worth telling the user while it happens.
    public enum Alert: String, Sendable, CaseIterable {
        /// "At least" has been met.
        case reached
        /// "At most" is about to be used up.
        case nearLimit
        /// "At most" has been used up.
        case overLimit
    }

    /// What there is to say once `spent` seconds have gone to the tag. Near
    /// the limit means a fifth of it left, and never more than a quarter hour.
    public func alert(at spent: TimeInterval) -> Alert? {
        switch kind {
        case .atLeast: return spent >= seconds ? .reached : nil
        case .atMost:
            if spent > seconds { return .overLimit }
            return seconds - spent <= min(seconds * 0.2, 900) ? .nearLimit : nil
        }
    }
}

/// A label for activity, either a built-in preset (`key` set) or user-defined.
public struct Tag: Codable, Identifiable, Hashable, Sendable,
    FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    /// Stable identifier of a preset tag; nil for custom tags.
    public var key: String?
    public var name: String
    public var colorIndex: Int
    public var enabled: Bool
    public var sortOrder: Int
    public var role: TagRole
    /// The tag's name in particular languages, by code ("en", "zh-Hans",
    /// "ru"). A language without one shows `name`, translated for a preset.
    public var names: [String: String]?
    /// Tells a custom tag apart on every Mac, whatever it is renamed to.
    public var uid: String?

    public static let databaseTableName = "tag"

    public init(id: Int64? = nil, key: String? = nil, name: String,
                colorIndex: Int, enabled: Bool = true, sortOrder: Int, role: TagRole? = nil) {
        self.id = id
        self.key = key
        self.name = name
        self.colorIndex = colorIndex
        self.enabled = enabled
        self.sortOrder = sortOrder
        self.role = role ?? TagRole.initial(key: key)
    }

    /// The name to show in `language`, before a preset's translation.
    public func name(in language: String) -> String? {
        guard let own = names?[language]?.trimmingCharacters(in: .whitespaces), !own.isEmpty else { return nil }
        return own
    }

    /// Every name the tag goes by, for finding it by name.
    public var allNames: [String] { [name] + (names.map { Array($0.values) } ?? []) }

    /// The language a name is most likely written in, judged by its letters.
    public static func language(of text: String) -> String {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF: return "zh-Hans"
            case 0x0400...0x04FF: return "ru"
            default: continue
            }
        }
        return "en"
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var isPreset: Bool { key != nil }
}

/// Another Mac whose records were brought in through the sync folder.
public struct SyncedDevice: Codable, Identifiable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public var id: String
    /// The name that Mac gave itself.
    public var name: String
    public var lastSeen: Date?
    /// A name given to it on this Mac, shown instead of `name`.
    public var alias: String?

    public static let databaseTableName = "device"

    public var displayName: String {
        if let alias, !alias.isEmpty { return alias }
        return name
    }

    public init(id: String, name: String, lastSeen: Date? = nil) {
        self.id = id
        self.name = name
        self.lastSeen = lastSeen
    }
}

/// Tags and rules in a form that can be written to a file and applied on
/// another Mac. Presets are matched by key, custom tags by name.
public struct TaggingSnapshot: Codable, Equatable, Sendable {
    public struct RuleEntry: Codable, Equatable, Sendable {
        public var field: RuleField
        public var op: RuleOp
        public var value: String
    }

    /// A rule with more than one condition. Kept apart from `rules`: a Mac on
    /// an older version would otherwise apply its first condition alone.
    public struct CombinedEntry: Codable, Equatable, Sendable {
        public var conditions: [RuleEntry]
    }

    public struct ProjectEntry: Codable, Equatable, Sendable {
        public var id: String
        public var name: String?
        public var into: String?
    }

    public struct TagEntry: Codable, Equatable, Sendable {
        public var key: String?
        public var name: String
        public var colorIndex: Int
        public var enabled: Bool
        public var sortOrder: Int
        public var rules: [RuleEntry]
        public var role: TagRole?
        public var goal: GoalEntry?
        public var names: [String: String]?
        public var combined: [CombinedEntry]?
        /// A goal per week; `goal` is per day, as older versions know it.
        public var weekGoal: GoalEntry?
        public var uid: String?
    }

    public struct GoalEntry: Codable, Equatable, Sendable {
        public var kind: Goal.Kind
        public var minutes: Int
    }

    public var updated: Date
    public var tags: [TagEntry]
    /// Which fields the writer knows. Nil from versions before 1.0, whose
    /// snapshots say nothing about combined rules, weekly goals or projects.
    public var format: Int?
    public var projects: [ProjectEntry]?
    /// Sites counted towards a project, by host.
    public var projectSites: [String: String]?

    public static let currentFormat = 2
}

/// What the user changed about a project that was found by its folder: its
/// name, or that it belongs to another project.
public struct ProjectInfo: Codable, Identifiable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    /// `ProjectResolver.Project.id` as found, or one of its own for a project
    /// that has no folder.
    public var id: String
    public var name: String?
    /// The project this one is counted as.
    public var into: String?

    public static let databaseTableName = "project"

    public init(id: String, name: String? = nil, into: String? = nil) {
        self.id = id
        self.name = name
        self.into = into
    }
}

/// A site whose pages count towards a project.
public struct ProjectSite: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public var host: String
    public var project: String

    public static let databaseTableName = "projectSite"

    public init(host: String, project: String) {
        self.host = host
        self.project = project
    }
}

/// A tag the user put on, or took off, one specific event by hand.
public struct ManualTag: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public var eventID: Int64
    public var tagID: Int64
    /// True when an automatically applied tag was removed from this event.
    public var removed: Bool

    public static let databaseTableName = "eventTag"

    public init(eventID: Int64, tagID: Int64, removed: Bool = false) {
        self.eventID = eventID
        self.tagID = tagID
        self.removed = removed
    }
}

public enum RuleField: String, Codable, CaseIterable, Sendable {
    case app, category, path, url, title
}

public enum RuleOp: String, Codable, CaseIterable, Sendable {
    case equals, contains, hasPrefix
}

/// One thing a rule looks for.
public struct RuleCondition: Codable, Hashable, Sendable {
    public var field: RuleField
    public var op: RuleOp
    public var value: String

    public init(field: RuleField, op: RuleOp, value: String) {
        self.field = field
        self.op = op
        self.value = value
    }

    public func matches(_ e: ActivityEvent) -> Bool {
        let needle = value.lowercased()
        guard !needle.isEmpty else { return false }
        let candidates: [String]
        switch field {
        case .app: candidates = [e.bundleID, e.appName]
        case .category: candidates = [e.category ?? ""]
        case .path: candidates = [e.path ?? ""]
        case .url: candidates = [e.url ?? ""]
        case .title: candidates = [e.title]
        }
        return candidates.contains { raw in
            let hay = raw.lowercased()
            guard !hay.isEmpty else { return false }
            switch op {
            case .equals: return hay == needle
            case .contains: return hay.contains(needle)
            case .hasPrefix: return hay.hasPrefix(needle)
            }
        }
    }
}

/// Applies a tag automatically to what meets its condition, or all of them
/// when there are several.
public struct Rule: Codable, Identifiable, Hashable, Sendable,
    FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var tagID: Int64
    public var field: RuleField
    public var op: RuleOp
    public var value: String
    /// Further conditions, all of which have to be met as well.
    public var also: [RuleCondition]?

    public static let databaseTableName = "rule"

    public init(id: Int64? = nil, tagID: Int64, conditions: [RuleCondition]) {
        let first = conditions.first ?? RuleCondition(field: .app, op: .equals, value: "")
        self.init(id: id, tagID: tagID, field: first.field, op: first.op, value: first.value)
        also = conditions.count > 1 ? Array(conditions.dropFirst()) : nil
    }

    public var conditions: [RuleCondition] { [RuleCondition(field: field, op: op, value: value)] + (also ?? []) }

    public init(id: Int64? = nil, tagID: Int64, field: RuleField, op: RuleOp, value: String) {
        self.id = id
        self.tagID = tagID
        self.field = field
        self.op = op
        self.value = value
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public func matches(_ e: ActivityEvent) -> Bool {
        conditions.allSatisfy { $0.matches(e) }
    }
}
