import Foundation

/// The `trace` command-line tool: questions about what was recorded, answered
/// as text or JSON. It only reads; nothing here changes the database.
public enum CommandLineTool {
    public struct Failure: Error, Equatable {
        public let message: String
        /// The command was typed wrong, as opposed to something going wrong.
        public let isUsage: Bool
    }

    /// Raised when the meaning of a JSON field changes; new fields do not raise it.
    public static let schema = 1

    public static let help = """
    trace: read what Trace has recorded. It never changes anything.

    Usage
      trace report   [period] [filters] [--limit N] [--json]
      trace events   [period] [filters] [--limit N] [--json | --csv]
      trace sessions [period] [--json]
      trace tags     [--json]
      trace version
      trace help

    Period (today when left out)
      today | yesterday | week | month | year
      2026-12-03                      one day
      --from 2026-12-01 --to 2026-12-03
                                      both days included; --to is today when left out

    Filters
      --tag NAME        only time counted as this tag; "untagged" for time with none
      --app NAME        only this app, by name or bundle identifier
      --project NAME    only files of this project

    Other
      --limit N         report: rows per list (10 as text, all as JSON)
                        events: the last N records
      --db PATH         read another database file
      --json            JSON instead of text

    Examples
      trace report week
      trace report month --project Trace --json
      trace events yesterday --tag Study --csv > study.csv

    Times are in this Mac's time zone. Built-in tags are named in English.
    """

    // MARK: Arguments

    struct Options: Equatable {
        enum Format: Equatable { case text, json, csv }

        var command = "help"
        var period: String?
        var from: String?
        var to: String?
        var tag: String?
        var app: String?
        var project: String?
        var limit: Int?
        var database: String?
        var format = Format.text
    }

    static func usage(_ message: String) -> Failure {
        Failure(message: message + "\nRun \"trace help\" to see what is possible.", isUsage: true)
    }

    static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var words: [String] = []
        var index = 0
        func value(for name: String) throws -> String {
            index += 1
            guard index < arguments.count else { throw usage("\(name) needs a value.") }
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-h", "--help": options.command = "help"; return options
            case "--version": options.command = "version"; return options
            case "--json": options.format = .json
            case "--csv": options.format = .csv
            case "--from": options.from = try value(for: argument)
            case "--to": options.to = try value(for: argument)
            case "--tag": options.tag = try value(for: argument)
            case "--app": options.app = try value(for: argument)
            case "--project": options.project = try value(for: argument)
            case "--db": options.database = try value(for: argument)
            case "--limit":
                guard let limit = Int(try value(for: argument)), limit > 0 else {
                    throw usage("--limit needs a number above zero.")
                }
                options.limit = limit
            default:
                guard !argument.hasPrefix("-") else { throw usage("Unknown option \(argument).") }
                words.append(argument)
            }
            index += 1
        }
        guard let command = words.first else { return options }
        options.command = command
        guard words.count <= 2 else { throw usage("Too many words: \(words.dropFirst(2).joined(separator: " ")).") }
        options.period = words.count == 2 ? words[1] : nil

        switch command {
        case "help", "version":
            break
        case "report", "events", "sessions", "tags":
            if options.format == .csv, command != "events" { throw usage("--csv is for \"trace events\" only.") }
            if command == "tags", options.period != nil || options.from != nil || options.to != nil {
                throw usage("\"trace tags\" takes no period.")
            }
            if command == "tags" || command == "sessions",
               options.tag != nil || options.app != nil || options.project != nil || options.limit != nil {
                throw usage("\"trace \(command)\" takes no filters.")
            }
            if options.period != nil, options.from != nil || options.to != nil {
                throw usage("Give a period or --from and --to, not both.")
            }
            if options.to != nil, options.from == nil { throw usage("--to needs --from.") }
        default:
            throw usage("Unknown command \"\(command)\".")
        }
        return options
    }

    /// The time span a command is about. It never reaches past the end of today.
    static func range(_ options: Options, now: Date, calendar: Calendar) throws -> DateInterval {
        let today = calendar.startOfDay(for: now)
        func next(_ day: Date) -> Date { calendar.date(byAdding: .day, value: 1, to: day) ?? day + 86_400 }
        func day(_ text: String) throws -> Date {
            let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
            guard parts.count == 3, let year = parts[0], let month = parts[1], let dayOfMonth = parts[2],
                  let date = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth)),
                  calendar.dateComponents([.year, .month, .day], from: date)
                      == DateComponents(year: year, month: month, day: dayOfMonth) else {
                throw usage("\"\(text)\" is not a day. Write it like 2026-12-03.")
            }
            return date
        }

        var start = today, end = next(today)
        if let from = options.from {
            start = try day(from)
            end = next(try options.to.map(day) ?? today)
            guard end > start else { throw usage("--to is before --from.") }
        } else {
            switch options.period ?? "today" {
            case "today":
                break
            case "yesterday":
                start = calendar.date(byAdding: .day, value: -1, to: today) ?? today - 86_400
                end = today
            case "week", "month", "year":
                let unit: Calendar.Component = options.period == "week" ? .weekOfYear : options.period == "month" ? .month : .year
                if let whole = calendar.dateInterval(of: unit, for: now) { (start, end) = (whole.start, whole.end) }
            case let text:
                start = try day(text)
                end = next(start)
            }
        }
        guard start <= today else { throw usage("That period has not started yet.") }
        return DateInterval(start: start, end: min(end, next(today)))
    }

    // MARK: Running a command

    /// Runs one command and returns what it prints. `open` gets the path
    /// given with `--db`, or nil for the usual database.
    public static func run(_ arguments: [String], version: String = "", now: Date = Date(),
                           calendar: Calendar = .current, projects: ProjectResolver = ProjectResolver(),
                           open: (String?) throws -> EventStore) throws -> String {
        let options = try parse(arguments)
        switch options.command {
        case "help": return help + "\n"
        case "version": return (version.isEmpty ? "trace" : "trace \(version)") + "\n"
        default: break
        }

        let store = try open(options.database)
        let output = Output(calendar: calendar)
        if options.command == "tags" { return try tags(store, options, output) }

        let range = try range(options, now: now, calendar: calendar)
        let tagger = try store.tagger()
        projects.apply(try store.projectInfos(), sites: try store.projectSites())
        if options.command == "sessions" { return try sessions(store, range, now, options, output) }

        var events = try store.events(from: range.start, to: range.end)
        if let wanted = options.tag {
            let known = try store.tags()
            let untagged = ["untagged", "none"].contains(wanted.lowercased())
            let tag = known.first { tag in tag.allNames.contains { same($0, wanted) } || same(tag.key ?? "", wanted) }
            guard untagged || tag != nil else {
                throw Failure(message: "There is no tag named \"\(wanted)\". The tags are: "
                    + known.map(\.name).joined(separator: ", ") + ".", isUsage: false)
            }
            events = events.filter { tagger.primary(for: $0)?.id == tag?.id }
        }
        if let wanted = options.app {
            events = events.filter { same($0.appName, wanted) || same($0.bundleID, wanted) }
        }
        if let wanted = options.project {
            events = events.filter { event in
                projects.project(for: event).map { same($0.name, wanted) } ?? false
            }
        }
        return options.command == "events"
            ? try self.events(events, range, tagger, options, output)
            : try report(events, range, tagger, projects, options, output, calendar)
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    // MARK: Commands

    private static func report(_ events: [ActivityEvent], _ range: DateInterval, _ tagger: Tagger,
                               _ projects: ProjectResolver, _ options: Options, _ output: Output,
                               _ calendar: Calendar) throws -> String {
        let report = Analyzer.report(events, in: range, tagger: tagger, calendar: calendar, projects: projects)
        func top<T>(_ list: [T]) -> [T] {
            Array(list.prefix(options.limit ?? (options.format == .json ? .max : 10)))
        }
        let apps = top(report.byApp), sites = top(report.sites), files = top(report.files)
        // By name, as --project asks for them.
        let projectTotals = top(Dictionary(grouping: report.projects, by: \.label)
            .map { ItemTotal(label: $0.key, seconds: $0.value.reduce(0) { $0 + $1.seconds }) }
            .sorted { $0.seconds > $1.seconds })

        if options.format == .json {
            func tags(_ totals: [TagTotal]) -> [[String: Any]] {
                totals.map { ["name": $0.tag?.name ?? NSNull(), "key": $0.tag?.key ?? NSNull(), "seconds": output.seconds($0.seconds)] as [String: Any] }
            }
            return try output.json(range, [
                "total_seconds": output.seconds(report.total),
                "tags": tags(report.byTag),
                "apps": apps.map { ["name": $0.appName, "bundle_id": $0.bundleID, "tag": $0.tag?.name ?? NSNull(),
                                     "seconds": output.seconds($0.seconds)] as [String: Any] },
                "projects": projectTotals.map { ["name": $0.label, "seconds": output.seconds($0.seconds)] as [String: Any] },
                "sites": sites.map { ["host": $0.label, "seconds": output.seconds($0.seconds)] as [String: Any] },
                "files": files.map { ["path": $0.label, "seconds": output.seconds($0.seconds)] as [String: Any] },
                "days": report.days.map { ["date": output.day($0.day), "total_seconds": output.seconds($0.total),
                                           "tags": tags($0.byTag)] as [String: Any] },
            ] as [String: Any])
        }

        var lines = [output.title(range), "Total  " + output.duration(report.total)]
        guard report.total > 0 else { return lines.joined(separator: "\n") + "\nNothing was recorded.\n" }
        func section(_ title: String, _ rows: [(String, TimeInterval)], share: Bool = false) {
            guard !rows.isEmpty else { return }
            lines += ["", title]
            lines += output.table(rows, of: share ? report.total : nil)
        }
        section("Tags", report.byTag.map { ($0.tag?.name ?? "Untagged", $0.seconds) }, share: true)
        if report.days.count > 1 {
            section("Days", report.days.map { (output.day($0.day) + "  " + output.weekday($0.day), $0.total) })
        }
        section("Apps", apps.map { ($0.appName, $0.seconds) })
        section("Projects", projectTotals.map { ($0.label, $0.seconds) })
        section("Sites", sites.map { ($0.label, $0.seconds) })
        section("Files", files.map { (Analyzer.abbreviate($0.label), $0.seconds) })
        return lines.joined(separator: "\n") + "\n"
    }

    private static func events(_ all: [ActivityEvent], _ range: DateInterval, _ tagger: Tagger,
                               _ options: Options, _ output: Output) throws -> String {
        let events = options.limit.map { Array(all.suffix($0)) } ?? all
        switch options.format {
        case .csv:
            return Analyzer.csv(events, tagger: tagger)
        case .json:
            return try output.json(range, ["events": events.map { event -> [String: Any] in
                ["start": output.time(event.start), "end": output.time(event.end),
                 "seconds": output.seconds(event.duration),
                 "app": event.appName, "bundle_id": event.bundleID, "title": event.title,
                 "path": event.path ?? NSNull(), "url": event.url ?? NSNull(),
                 "tags": tagger.tags(for: event).map(\.name),
                 "device": event.device.isEmpty ? NSNull() : event.device as Any]
            }])
        case .text:
            var lines = [output.title(range)]
            if events.isEmpty { lines.append("Nothing was recorded.") }
            let manyDays = range.duration > 86_400
            for event in events {
                let what = event.path.map(Analyzer.abbreviate) ?? event.host ?? event.title
                let tag = tagger.primary(for: event)?.name ?? "Untagged"
                lines.append((manyDays ? output.day(event.start) + " " : "") + output.clock(event.start)
                    + "  " + Output.pad(output.duration(event.duration), to: 7, left: true)
                    + "  " + Output.pad(tag, to: 12) + "  " + event.appName + (what.isEmpty ? "" : " · " + what))
            }
            return lines.joined(separator: "\n") + "\n"
        }
    }

    private static func sessions(_ store: EventStore, _ range: DateInterval, _ now: Date,
                                 _ options: Options, _ output: Output) throws -> String {
        let tags = try store.tags()
        let sessions = try store.sessions().filter { $0.start < range.end && ($0.end ?? now) > range.start }
        func tag(_ session: FocusSession) -> Tag? { tags.first { $0.id == session.tagID } }

        if options.format == .json {
            return try output.json(range, ["sessions": sessions.map { session -> [String: Any] in
                ["tag": tag(session)?.name ?? NSNull(), "key": tag(session)?.key ?? NSNull(),
                 "start": output.time(session.start), "end": session.end.map(output.time) ?? NSNull(),
                 "seconds": output.seconds(session.duration(at: now)), "running": session.isRunning,
                 "planned_minutes": session.targetMinutes ?? NSNull(),
                 "device": session.device.isEmpty ? NSNull() : session.device as Any]
            }])
        }
        var lines = [output.title(range)]
        if sessions.isEmpty { lines.append("No sessions.") }
        let manyDays = range.duration > 86_400
        for session in sessions {
            lines.append((manyDays ? output.day(session.start) + " " : "") + output.clock(session.start) + " – "
                + (session.end.map(output.clock) ?? "now  ")
                + "  " + Output.pad(output.duration(session.duration(at: now)), to: 7, left: true)
                + "  " + (tag(session)?.name ?? "?")
                + (session.targetMinutes.map { "  (planned \($0)m)" } ?? ""))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func tags(_ store: EventStore, _ options: Options, _ output: Output) throws -> String {
        let tags = try store.tags(), rules = try store.rules(), goals = try store.goals()
        if options.format == .json {
            let roles: [TagRole: String] = [.neutral: "neutral", .focus: "focus", .distraction: "distraction"]
            return try output.json(nil, ["tags": tags.map { tag -> [String: Any] in
                let goal = goals.first { $0.tagID == tag.id }
                return ["name": tag.name, "key": tag.key ?? NSNull(), "enabled": tag.enabled,
                        "role": roles[tag.role] ?? "neutral",
                        "goal": goal.map { ["kind": $0.kind == .atLeast ? "at_least" : "at_most", "minutes": $0.minutes, "per": $0.period.rawValue] as Any }
                            ?? NSNull(),
                        "rules": rules.filter { $0.tagID == tag.id }.map { rule -> [String: Any] in
                            func entry(_ c: RuleCondition) -> [String: Any] { ["field": c.field.rawValue, "op": c.op.rawValue, "value": c.value] }
                            var result = entry(rule.conditions[0])
                            if let also = rule.also { result["and"] = also.map(entry) }
                            return result
                        }]
            }])
        }
        var lines: [String] = []
        for tag in tags {
            let count = rules.filter { $0.tagID == tag.id }.count
            let goal = goals.first { $0.tagID == tag.id }.map { "  goal: \($0.kind == .atLeast ? "at least" : "at most") \($0.minutes)m\($0.period == .week ? " a week" : "")" } ?? ""
            lines.append(Output.pad(tag.name, to: 16) + "  \(count) rule\(count == 1 ? "" : "s")"
                + goal + (tag.enabled ? "" : "  (off)"))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Dates, durations and tables the way the tool prints them.
struct Output {
    let calendar: Calendar
    private let dayFormat = DateFormatter()
    private let clockFormat = DateFormatter()
    private let timeFormat = ISO8601DateFormatter()

    init(calendar: Calendar) {
        self.calendar = calendar
        for (format, pattern) in [(dayFormat, "yyyy-MM-dd"), (clockFormat, "HH:mm")] {
            format.locale = Locale(identifier: "en_US_POSIX")
            format.calendar = calendar
            format.timeZone = calendar.timeZone
            format.dateFormat = pattern
        }
        timeFormat.timeZone = calendar.timeZone
        timeFormat.formatOptions = [.withInternetDateTime]
    }

    func day(_ date: Date) -> String { dayFormat.string(from: date) }
    func clock(_ date: Date) -> String { clockFormat.string(from: date) }
    func time(_ date: Date) -> String { timeFormat.string(from: date) }
    func seconds(_ interval: TimeInterval) -> Int { Int(interval.rounded()) }

    func weekday(_ date: Date) -> String {
        ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][(calendar.component(.weekday, from: date) + 6) % 7]
    }

    /// The last day inside `range`, whose end is the start of the day after.
    private func lastDay(_ range: DateInterval) -> Date { range.end.addingTimeInterval(-1) }

    func title(_ range: DateInterval) -> String {
        let first = day(range.start), last = day(lastDay(range))
        return first == last ? first + "  " + weekday(range.start) : first + " to " + last
    }

    func duration(_ interval: TimeInterval) -> String {
        let total = seconds(interval)
        let hours = total / 3600, minutes = total % 3600 / 60
        if hours > 0 { return "\(hours)h " + (minutes < 10 ? "0" : "") + "\(minutes)m" }
        return minutes > 0 ? "\(minutes)m" : "\(total)s"
    }

    /// Name, duration and optionally the share of `whole`, in aligned columns.
    func table(_ rows: [(String, TimeInterval)], of whole: TimeInterval?) -> [String] {
        let shown = rows.map { (Self.fit($0.0, to: 56), $0.1) }
        let width = shown.map { Self.width($0.0) }.max() ?? 0
        return shown.map { label, seconds in
            var line = "  " + Self.pad(label, to: width) + "  " + Self.pad(duration(seconds), to: 7, left: true)
            if let whole, whole > 0 {
                line += "  " + Self.pad("\(Int((seconds / whole * 100).rounded()))%", to: 4, left: true)
            }
            return line
        }
    }

    func json(_ range: DateInterval?, _ fields: [String: Any]) throws -> String {
        var object = fields
        object["schema"] = CommandLineTool.schema
        if let range {
            object["from"] = day(range.start)
            object["to"] = day(lastDay(range))
        }
        let data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    // MARK: Columns

    /// Columns a string takes in a terminal: Chinese, Japanese and Korean
    /// characters are two wide.
    static func width(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + width($1) }
    }

    private static func width(_ scalar: Unicode.Scalar) -> Int {
        switch scalar.value {
        case 0x0300...0x036F, 0x200B...0x200F, 0xFE00...0xFE0F: return 0
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F,
             0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1FAFF, 0x20000...0x3FFFD: return 2
        default: return 1
        }
    }

    static func pad(_ text: String, to columns: Int, left: Bool = false) -> String {
        let space = String(repeating: " ", count: max(0, columns - width(text)))
        return left ? space + text : text + space
    }

    /// Shortens `text` to at most `columns`, keeping its end, which is the
    /// telling part of a path.
    static func fit(_ text: String, to columns: Int) -> String {
        guard width(text) > columns else { return text }
        var kept = Substring(text)
        while width(String(kept)) > columns - 1, !kept.isEmpty { kept = kept.dropFirst() }
        return "…" + kept
    }
}
