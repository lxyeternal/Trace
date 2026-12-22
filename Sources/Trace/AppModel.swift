import AppKit
import Combine
import ServiceManagement
import SwiftUI
import TraceCore
import UniformTypeIdentifiers

enum Appearance: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }
}

enum Pane: String, CaseIterable, Identifiable {
    case day, timeline, calendar, focus, reports, tags, rules
    var id: String { rawValue }
}

/// How the Day page shows what happened, under its ribbon.
enum DayMode: String, CaseIterable, Identifiable {
    case summary, timeline, lanes, records
    var id: String { rawValue }
}

/// What the summary of a day is sorted by.
enum DayGrouping: String, CaseIterable, Identifiable {
    case tag, app, document, project
    var id: String { rawValue }
}

/// What the Tags page shows.
enum TagSection: String, CaseIterable, Identifiable {
    case tags, projects
    var id: String { rawValue }
}

/// What the Rules page shows.
enum RuleSection: String, CaseIterable, Identifiable {
    case all, untagged
    var id: String { rawValue }
}

enum CalendarMode: String, CaseIterable, Identifiable {
    case day, week, month, year
    var id: String { rawValue }
    var component: Calendar.Component {
        switch self {
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }
}

enum ReportPeriod: String, CaseIterable, Identifiable {
    case week, month, year
    var id: String { rawValue }
    var component: Calendar.Component {
        switch self {
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }
}

/// App-wide state: settings, navigation, the selected day and everything
/// derived from it.
@MainActor
final class AppModel: ObservableObject {
    let store: EventStore
    let watcher: ActivityWatcher
    let databaseURL: URL?
    /// Started with `--demo`: made-up data in memory, nothing recorded.
    let isDemo: Bool

    // Navigation and selection, shared so one page can send you to another.
    @Published var pane: Pane = .day
    /// The sidebar is folded away to leave the pages more room.
    @Published var sidebarHidden = UserDefaults.standard.bool(forKey: "sidebarHidden") {
        didSet { UserDefaults.standard.set(sidebarHidden, forKey: "sidebarHidden") }
    }
    /// Asks the page's search field to take the keyboard; the field clears it.
    @Published var wantsSearch = false
    @Published var dayMode: DayMode = .summary
    @Published var grouping: DayGrouping = .tag
    /// Everything, web pages or files on the Timeline page.
    @Published var timelineKind: TimelineKind = .all
    @Published var timelineLayout = TimelineLayout(rawValue: UserDefaults.standard.string(forKey: "timelineLayout") ?? "") ?? .hours {
        didSet { if !isDemo { UserDefaults.standard.set(timelineLayout.rawValue, forKey: "timelineLayout") } }
    }
    @Published var tagSection: TagSection = .tags
    @Published var ruleSection: RuleSection = .all
    /// The tag open on the Tags page.
    @Published var openTag: Int64?
    @Published var activityFilter: ActivityFilter? { didSet { memo.removeAll() } }
    @Published var query = "" { didSet { memo.removeAll(); if query.isEmpty { searchesAllDays = false } } }
    /// The Timeline page looks through every day, not only the one shown.
    @Published var searchesAllDays = false
    @Published var tagFilter: Int64? { didSet { memo.removeAll() } }
    /// A stretch of the day picked on the ribbon. Everything under the
    /// ribbon is about this stretch alone.
    @Published var selection: DateInterval? { didSet { if selection != oldValue { selectedIDs = [] } } }
    /// The records picked in the list; several can be edited at once.
    @Published var selectedIDs: Set<Int64> = []
    @Published var reportPeriod: ReportPeriod = .week
    @Published var reportAnchor = Date()
    /// The rule being written or changed, wherever that was asked for.
    @Published var ruleDraft: RuleDraft?
    /// The stretch of time away that is being written down.
    @Published var offlineDraft: DateInterval?
    /// Time away the user has just come back from and has not explained yet.
    @Published var awayQuestion: DateInterval?
    /// A short note at the foot of the window, with something to do about it.
    @Published var toast: Toast?
    /// Changes that can be taken back, and those that were.
    @Published private(set) var undoStack: [Change] = []
    @Published private(set) var redoStack: [Change] = []
    private var toastTimer: DispatchWorkItem?
    var lastGoalCheck = Date.distantPast
    @Published var showsOnboarding: Bool
    /// The short guide to the app, shown once after setup and from the Help menu.
    @Published var showsTour = false

    /// The calendar day the clock was last seen in.
    private var today = Calendar.current.startOfDay(for: Date())
    @Published var day = Calendar.current.startOfDay(for: Date()) {
        didSet { selection = nil; selectedIDs = []; reload() }
    }
    @Published private(set) var events: [ActivityEvent] = []
    @Published private(set) var summary = DaySummary()
    @Published private(set) var blocks: [Block] = []
    /// Stretches between the first and the last record in which nothing was
    /// recorded on this Mac.
    @Published private(set) var gaps: [DateInterval] = []
    /// Time per tag in the week of the selected day, for weekly goals.
    @Published private(set) var weekSeconds: [Int64: TimeInterval] = [:]
    /// Sound and microphone records of the selected day.
    @Published private(set) var background: [ActivityEvent] = []
    @Published private(set) var focus = FocusSummary()
    @Published private(set) var goals: [Goal] = []
    /// Days in a row each goal has been met, keyed by goal id.
    @Published private(set) var streaks: [Int64: Int] = [:]
    let projects = ProjectResolver()
    /// Sessions started by hand, on this Mac and the others.
    @Published private(set) var sessions: [FocusSession] = []
    /// The session running on this Mac.
    @Published private(set) var running: FocusSession?
    /// The present moment, refreshed every second while a session runs.
    @Published private(set) var clock = Date()
    private var sessionTimer: Timer?
    /// When the next automatic sync is due.
    @Published private(set) var nextSync: Date?
    @Published private(set) var yesterdayTotal: TimeInterval = 0
    @Published private(set) var tags: [Tag] = []
    @Published private(set) var rules: [Rule] = []
    @Published private(set) var tagger = Tagger(tags: [], rules: [])
    /// Bumped whenever tags, rules or manual tags change.
    @Published private(set) var revision = 0

    @Published var appearance: Appearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance"); applyAppearance() }
    }
    @Published var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "language"); L10n.apply(language) }
    }
    @Published var idleMinutes: Int {
        didSet { UserDefaults.standard.set(idleMinutes, forKey: "idleMinutes"); watcher.idleThreshold = TimeInterval(idleMinutes * 60) }
    }
    @Published var captureTitles: Bool {
        didSet { UserDefaults.standard.set(captureTitles, forKey: "captureTitles"); watcher.captureTitles = captureTitles }
    }
    @Published var captureTelegramChats: Bool {
        didSet {
            UserDefaults.standard.set(captureTelegramChats, forKey: "captureTelegramChats")
            watcher.captureTelegramChats = captureTelegramChats
        }
    }
    @Published var captureFiles: Bool {
        didSet { UserDefaults.standard.set(captureFiles, forKey: "captureFiles"); watcher.captureFiles = captureFiles }
    }
    @Published var captureBackground: Bool {
        didSet { UserDefaults.standard.set(captureBackground, forKey: "captureBackground"); watcher.captureBackground = captureBackground }
    }
    @Published var captureOpenApps: Bool {
        didSet { UserDefaults.standard.set(captureOpenApps, forKey: "captureOpenApps"); watcher.captureOpenApps = captureOpenApps }
    }
    @Published var anySoundMeansPresent: Bool {
        didSet { UserDefaults.standard.set(anySoundMeansPresent, forKey: "anySoundMeansPresent"); watcher.anySoundMeansPresent = anySoundMeansPresent }
    }
    /// Whether the day's calendar events are shown beside the lanes.
    @Published private(set) var showsCalendar: Bool
    /// The user or the system said no to reading calendars.
    @Published private(set) var calendarDenied = false
    /// What the calendar holds for the displayed day; empty unless shown.
    @Published private(set) var schedule = Schedule()
    /// The same day's events as they were read.
    private var calendarEntries: [CalendarEntry] = []
    /// How much the Calendar page shows at once.
    @Published var calendarMode: CalendarMode {
        didSet { UserDefaults.standard.set(calendarMode.rawValue, forKey: "calendarMode") }
    }
    /// A day inside what the Calendar page shows. Unlike `day` it may lie ahead.
    @Published var calendarDate = Calendar.current.startOfDay(for: Date())
    /// What the Calendar page worked out, kept for a minute: a year of
    /// records is too much to go through on every refresh.
    private var calendarMemo: [String: (at: Date, value: Any)] = [:]
    private var calendarMemoStamp = ""
    /// Recorded time per day, kept by month.
    private var monthTotals: [Date: (stamp: String, at: Date, days: [Date: DayTotal])] = [:]
    private var monthsLoading: Set<Date> = []
    /// Bumped when records of other days may have arrived or calendars changed.
    private var calendarEpoch = 0
    private let calendarReader = CalendarReader()
    private var calendarReload: DispatchWorkItem?
    /// Whether time away is taken out of a running session.
    @Published var pausesSessionsWhenAway: Bool {
        didSet { UserDefaults.standard.set(pausesSessionsWhenAway, forKey: "sessionAbsence") }
    }
    /// Whether to ask what the user did after time away.
    @Published var asksAfterAway: Bool {
        didSet { UserDefaults.standard.set(asksAfterAway, forKey: "asksAfterAway"); if !asksAfterAway { awayQuestion = nil } }
    }
    /// Whether to say when a goal is met or a limit is about to be used up.
    @Published var notifiesGoals: Bool {
        didSet { UserDefaults.standard.set(notifiesGoals, forKey: "notifiesGoals"); if notifiesGoals { Notifier.prepare() } }
    }
    /// Whether a copy of the database is made every week.
    @Published var backsUp: Bool { didSet { UserDefaults.standard.set(backsUp, forKey: "backsUp"); backUpIfDue() } }
    @Published var lastBackup: Date?
    /// Whether to look for new versions. Off unless the user turns it on:
    /// it is the only thing that makes Trace use the network.
    @Published var checksForUpdates: Bool {
        didSet { UserDefaults.standard.set(checksForUpdates, forKey: "checksForUpdates"); if checksForUpdates { lookForUpdate() } }
    }
    @Published var update: UpdateState = .unknown
    /// What was done to a session while the user was away, until dismissed.
    @Published var sessionNotice: SessionNotice?
    @Published var captureURLs: Bool {
        didSet { UserDefaults.standard.set(captureURLs, forKey: "captureURLs"); watcher.captureURLs = captureURLs }
    }
    /// Bundle identifiers of apps that are never recorded.
    @Published var excludedApps: [String] {
        didSet { UserDefaults.standard.set(excludedApps, forKey: "excludedApps"); watcher.excluded = Set(excludedApps) }
    }
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    // Sync through a shared folder.
    private(set) var deviceID: String
    /// This Mac's name as other Macs see it; the system's name unless changed.
    @Published var deviceName: String {
        didSet {
            let trimmed = deviceName.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: "deviceName")
            } else {
                UserDefaults.standard.set(trimmed, forKey: "deviceName")
            }
        }
    }
    /// Today's time per Mac, whatever the device filter; keyed by device id.
    @Published private(set) var deviceTotals: [String: TimeInterval] = [:]
    /// Time two Macs were in use at once on the selected day.
    private(set) var macOverlap: TimeInterval = 0
    @Published private(set) var syncFolder: String?
    @Published private(set) var lastSync: Date?
    @Published private(set) var syncError: String?
    @Published private(set) var isSyncing = false
    /// Other Macs whose records are in the database.
    @Published private(set) var devices: [SyncedDevice] = []
    /// Which Mac's records to show: nil for all, "" for this Mac, else a device id.
    @Published var deviceFilter: String? { didSet { reload() } }
    private var syncTimer: Timer?

    private var refresh: Timer?

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: ["captureTelegramChats": true, "captureTitles": true, "captureFiles": true, "captureURLs": true,
                                     "captureBackground": true, "captureOpenApps": true, "sessionAbsence": true,
                                     "asksAfterAway": true, "notifiesGoals": true, "backsUp": true])
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        language = AppLanguage(saved: defaults.string(forKey: "language") ?? "") ?? .system
        let minutes = defaults.integer(forKey: "idleMinutes")
        idleMinutes = minutes > 0 ? minutes : 3
        captureTitles = defaults.bool(forKey: "captureTitles")
        captureTelegramChats = defaults.bool(forKey: "captureTelegramChats")
        captureFiles = defaults.bool(forKey: "captureFiles")
        captureURLs = defaults.bool(forKey: "captureURLs")
        captureBackground = defaults.bool(forKey: "captureBackground")
        captureOpenApps = defaults.bool(forKey: "captureOpenApps")
        anySoundMeansPresent = defaults.bool(forKey: "anySoundMeansPresent")
        pausesSessionsWhenAway = defaults.bool(forKey: "sessionAbsence")
        asksAfterAway = defaults.bool(forKey: "asksAfterAway")
        notifiesGoals = defaults.bool(forKey: "notifiesGoals")
        backsUp = defaults.bool(forKey: "backsUp")
        checksForUpdates = defaults.bool(forKey: "checksForUpdates")
        showsCalendar = defaults.bool(forKey: "showsCalendar")
        calendarMode = CalendarMode(rawValue: defaults.string(forKey: "calendarMode") ?? "") ?? .day
        excludedApps = defaults.stringArray(forKey: "excludedApps") ?? []
        if let id = defaults.string(forKey: "deviceID") {
            deviceID = id
        } else {
            deviceID = UUID().uuidString.lowercased()
            defaults.set(deviceID, forKey: "deviceID")
        }
        syncFolder = defaults.string(forKey: "syncFolder")
        deviceName = CommandLine.arguments.contains("--demo") ? "MacBook Pro" : defaults.string(forKey: "deviceName") ?? Host.current().localizedName ?? "Mac"

        // Launch arguments, used for demos and screenshots; they are not saved.
        let args = CommandLine.arguments
        func value(after flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        let demo = args.contains("--demo")
        isDemo = demo
        if let override = value(after: "--language").flatMap({ AppLanguage(saved: $0) }) { language = override }
        if let override = value(after: "--appearance").flatMap(Appearance.init(rawValue:)) { appearance = override }
        showsOnboarding = !demo && !defaults.bool(forKey: "onboarded")
        // For trying sync without touching real data: a separate database
        // folder, sync folder and device identity for this run only.
        let dataDir = value(after: "--data-dir")
        if let override = value(after: "--sync-folder") { syncFolder = override }
        if let override = value(after: "--device-id") { deviceID = override }

        // Keep data in Application Support; fall back to memory if that fails
        // so the app still opens and can say what went wrong.
        var url: URL?
        var opened: EventStore?
        if !demo, let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) {
            let folder = dataDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? support.appendingPathComponent("Trace", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("trace.sqlite")
            let copy = folder.appendingPathComponent("Backups/before-1.0.sqlite")
            if let store = try? EventStore(path: file.path, copyBeforeUpdate: copy) {
                opened = store
                url = file
            }
        }
        store = opened ?? (try! EventStore())
        databaseURL = url
        watcher = ActivityWatcher(store: store)
        watcher.idleThreshold = TimeInterval(idleMinutes * 60)
        watcher.captureTitles = captureTitles
        watcher.captureTelegramChats = captureTelegramChats
        watcher.captureFiles = captureFiles
        watcher.captureURLs = captureURLs
        watcher.captureBackground = captureBackground
        watcher.captureOpenApps = captureOpenApps
        watcher.anySoundMeansPresent = anySoundMeansPresent
        watcher.excluded = Set(excludedApps)
        watcher.onReturn = { [weak self] left, back, asleep in self?.cameBack(left: left, back: back, asleep: asleep) }

        L10n.apply(language)
        if demo, let tags = try? store.tags(), let study = tags.first(where: { $0.key == "study" })?.id,
           let design = tags.first(where: { $0.key == "design" })?.id {
            // Two sessions on the demo day: a timed one and an open one, which
            // makes a design document of what the rules call office work.
            let day = Calendar.current.startOfDay(for: Date())
            _ = try? store.startSession(tagID: study, targetMinutes: 50, at: day.addingTimeInterval(790 * 60))
            _ = try? store.endSession(at: day.addingTimeInterval(840 * 60))
            _ = try? store.startSession(tagID: design, at: day.addingTimeInterval(900 * 60))
            _ = try? store.endSession(at: day.addingTimeInterval(962 * 60))
        }
        if demo {
            // Always a full day, whatever the clock says, so the demo never looks empty.
            let evening = Calendar.current.startOfDay(for: Date()).addingTimeInterval(21 * 3600)
            try? store.insert(DemoData.events(now: evening, days: 400) + DemoData.background(now: evening))
            if let tags = try? store.tags() {
                if let dev = tags.first(where: { $0.key == "dev" })?.id { try? store.setGoal(tagID: dev, kind: .atLeast, minutes: 240) }
                if let study = tags.first(where: { $0.key == "study" })?.id { try? store.setGoal(tagID: study, kind: .atLeast, minutes: 60) }
                if let fun = tags.first(where: { $0.key == "fun" })?.id { try? store.setGoal(tagID: fun, kind: .atMost, minutes: 45) }
            }
            if let last = (try? store.events(from: evening.addingTimeInterval(-86_400), to: evening))?.last {
                watcher.showDemo(Sample(bundleID: last.bundleID, appName: last.appName, title: last.title,
                                        path: last.path, url: last.url), since: last.start)
            }
        }
        if demo, args.contains("--demo-macs") { addDemoMac() }
        devices = (try? store.devices()) ?? []
        watchCalendar()
        reload()
        lastBackup = newestBackup
        // The delegate may be set up after the model.
        DispatchQueue.main.async { [weak self] in
            AppDelegate.shared?.openURL = { self?.open($0) }
            guard let self else { return }
            AppDelegate.shared?.menuBar = MenuBarController(model: self)
            guard !self.isDemo else { return }
            GlobalKeys.shared.perform = { [weak self] in self?.perform($0) }
            GlobalKeys.shared.start()
        }
        if !demo {
            watcher.start()
            // Not in the way of starting up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
                self?.backUpIfDue()
                if self?.checksForUpdates == true { self?.lookForUpdate() }
            }
            let sync = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.nextSync = Date().addingTimeInterval(300)
                    self?.syncNow()
                }
            }
            nextSync = Date().addingTimeInterval(300)
            runSessionTimer()
            RunLoop.main.add(sync, forMode: .common)
            syncTimer = sync
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.syncNow() }
        }

        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.followDay() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refresh = timer
        DispatchQueue.main.async { [weak self] in self?.applyAppearance() }
        if !demo, !showsOnboarding, !defaults.bool(forKey: "tourSeen") {
            // Someone who set Trace up before the guide existed sees it once.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showsTour = true }
        }
    }

    // MARK: Day

    var isToday: Bool { Calendar.current.isDateInToday(day) }
    var dayInterval: DateInterval {
        DateInterval(start: day, end: Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day + 86_400)
    }
    /// The current calendar week.
    var weekInterval: DateInterval {
        Calendar.current.dateInterval(of: .weekOfYear, for: Date()) ?? DateInterval(start: Date(), duration: 7 * 86_400)
    }
    /// Time between the first and last record of the day that was not recorded.
    var away: TimeInterval {
        guard let first = summary.first, let last = summary.last else { return 0 }
        return max(0, last.timeIntervalSince(first) - summary.total)
    }

    func shiftDay(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: delta, to: day),
              next <= Calendar.current.startOfDay(for: Date()) else { return }
        day = next
    }

    func goToToday() {
        day = Calendar.current.startOfDay(for: Date())
    }

    /// Whether the page in front is about one day, so that the day can be changed.
    var showsDay: Bool { pane == .day || pane == .timeline || pane == .focus }

    /// The latest moment that can have been recorded. The demo's day is
    /// always a full one.
    var latest: Date { isDemo ? max(Date(), Calendar.current.startOfDay(for: Date()).addingTimeInterval(21 * 3600)) : Date() }

    /// What the page under the ribbon is about: the stretch picked, or the day.
    var scope: DateInterval { selection ?? dayInterval }

    /// Puts the cursor in the search field, on the page that has one.
    func find() {
        if pane != .timeline { pane = .day }
        wantsSearch = true
    }

    func reload() {
        let interval = dayInterval
        tags = (try? store.tags()) ?? []
        rules = (try? store.rules()) ?? []
        sessions = (try? store.sessions()) ?? []
        running = sessions.last { $0.device.isEmpty && $0.isRunning }
        tagger = Tagger(tags: tags, rules: rules, manual: (try? store.manualTags()) ?? [], sessions: sessions,
                        reusing: tagger)
        memo.removeAll()
        events = events(in: interval)
        if devices.isEmpty {
            deviceTotals = [:]
        } else {
            var totals: [String: TimeInterval] = [:]
            for event in (try? store.events(from: interval.start, to: interval.end)) ?? [] {
                totals[event.device, default: 0] += Analyzer.clipped(event, to: interval)
            }
            deviceTotals = totals
        }
        macOverlap = devices.isEmpty ? 0 : Analyzer.overlap(events, in: interval)
        summary = Analyzer.summarize(events, in: interval, tagger: tagger)
        blocks = Analyzer.blocks(events, in: interval, tagger: tagger)
        projects.apply((try? store.projectInfos()) ?? [], sites: (try? store.projectSites()) ?? [])
        reloadGaps()
        background = ((try? store.background(from: interval.start, to: interval.end)) ?? [])
            .filter { deviceFilter == nil || $0.device == deviceFilter }
        focus = Analyzer.focus(events, in: interval, tagger: tagger)
        if isDemo {
            calendarEntries = DemoData.schedule(dayStarting: interval.start)
        } else if showsCalendar {
            calendarDenied = !calendarReader.hasAccess
            calendarEntries = calendarReader.entries(in: interval)
        } else {
            calendarEntries = []
        }
        schedule = Analyzer.schedule(calendarEntries, in: interval)
        goals = (try? store.goals()) ?? []
        reloadWeek()
        reloadStreaks()
        checkGoals()
        if let before = Calendar.current.date(byAdding: .day, value: -1, to: day) {
            // Today is compared with yesterday up to the same time.
            let until = isToday ? Calendar.current.date(byAdding: .day, value: -1, to: latest) ?? day : day
            let previous = DateInterval(start: before, end: min(max(until, before), day))
            yesterdayTotal = events(in: previous).reduce(0) { $0 + (Analyzer.clipped($1, to: previous)) }
        }
    }

    /// Only this Mac's: what was done while it was off can be written down
    /// here, not on another one.
    private func reloadGaps() {
        let own = events.filter(\.isLocal)
        guard (deviceFilter ?? "").isEmpty, let first = own.first?.start, let last = own.map(\.end).max() else {
            gaps = []
            return
        }
        let interval = dayInterval
        gaps = (try? store.gaps(from: max(first, interval.start), to: min(last, interval.end), atLeast: 300)) ?? []
    }

    private func reloadWeek() {
        guard goals.contains(where: { $0.period == .week }),
              let week = Calendar.current.dateInterval(of: .weekOfYear, for: day) else {
            weekSeconds = [:]
            return
        }
        let soFar = DateInterval(start: week.start, end: dayInterval.end)
        weekSeconds = Dictionary(uniqueKeysWithValues: Analyzer.summarize(events(in: soFar), in: soFar, tagger: tagger)
            .byTag.map { ($0.id, $0.seconds) })
    }

    /// Time spent towards a goal, on the selected day or in its week.
    func spent(on goal: Goal) -> TimeInterval {
        goal.period == .week ? weekSeconds[goal.tagID] ?? 0
                             : summary.byTag.first { $0.tag?.id == goal.tagID }?.seconds ?? 0
    }

    private var streaksKey = ""

    /// Streaks look back a month, so they are recomputed only when the day
    /// or the goals change.
    private func reloadStreaks() {
        let key = "\(day.timeIntervalSince1970)-\(revision)-\(goals.count)-\(deviceFilter ?? "*")"
        guard key != streaksKey else { return }
        streaksKey = key
        guard !goals.isEmpty, let from = Calendar.current.date(byAdding: .day, value: -60, to: day) else {
            streaks = [:]
            return
        }
        // Up to yesterday: today is added from the live summary by the view.
        let range = DateInterval(start: from, end: day)
        let days = Analyzer.report(events(in: range), in: range, tagger: tagger).days
        var result: [Int64: Int] = [:]
        for goal in goals where goal.period == .day {
            guard let id = goal.id, let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: day) else { continue }
            result[id] = Analyzer.streak(for: goal, days: days, today: yesterday)
        }
        streaks = result
    }

    /// Days in a row the goal has been met, counting today once it is met.
    func streak(for goal: Goal) -> Int {
        guard goal.period == .day else { return 0 }
        let before = streaks[goal.id ?? 0] ?? 0
        let spent = summary.byTag.first { $0.tag?.id == goal.tagID }?.seconds ?? 0
        // "At most" is only settled when the day is over.
        let metToday = goal.kind == .atLeast ? goal.isMet(by: spent) : (!isToday && summary.total > 0 && goal.isMet(by: spent))
        return before + (metToday ? 1 : 0)
    }

    // MARK: Sessions

    /// Sessions that overlap the selected day, for the Macs being shown.
    var daySessions: [FocusSession] {
        let day = dayInterval
        return sessions.filter { session in
            (deviceFilter == nil || session.device == deviceFilter)
                && session.start < day.end && (session.end ?? clock) > day.start
        }
    }

    /// From now until stopped (or for `minutes`), everything counts as `tag`.
    /// What time counts as right now, by what is in front or, while Trace
    /// itself is, by what came before it. Nothing while nothing is recorded.
    func countingNow(in events: [ActivityEvent]) -> Tagger.Counting? {
        guard !watcher.isPaused, !watcher.isIdle else { return nil }
        let latestEvent = events.last { $0.isLocal && $0.layer == Layer.front.rawValue && !$0.isOffline }
        guard let sample = watcher.current ?? latestEvent?.sample else { return nil }
        return tagger.counting(sample, at: latest, latest: latestEvent)
    }

    func startSession(_ tag: Tag, minutes: Int?) {
        guard let id = tag.id else { return }
        dropSlip()
        _ = try? store.startSession(tagID: id, targetMinutes: minutes)
        sessionNotice = nil
        watcher.splitNow()
        if !isDemo, minutes != nil || pausesSessionsWhenAway { Notifier.prepare() }
        changed()
        runSessionTimer()
    }

    /// A session of a few seconds was a click on the wrong tag.
    private func dropSlip() {
        if let running, let id = running.id, running.duration(at: Date()) < 10 { try? store.deleteSession(id: id) }
    }

    func stopSession(at end: Date = Date()) {
        dropSlip()
        _ = try? store.endSession(at: end)
        sessionNotice = nil
        watcher.splitNow()
        changed()
        runSessionTimer()
    }

    /// The user is back after `left`. A break is nothing; a longer absence is
    /// taken out of the running session; a very long one, or a Mac put to
    /// sleep, means the session was forgotten and ends where the user left.
    private func cameBack(left: Date, back: Date, asleep: TimeInterval) {
        ask(left: left, back: back)
        guard pausesSessionsWhenAway, !isDemo, let session = running, let id = session.id else { return }
        let left = max(left, session.start)
        let action = AbsenceRule.action(away: back.timeIntervalSince(left), asleep: asleep)
        guard action != .ignore, (try? store.endSession(at: left)) != nil else { return }
        let name = tags.first { $0.id == session.tagID }?.displayName ?? ""
        var notice = SessionNotice(kind: .ended, tagName: name, left: left, back: back, session: id)
        if action == .deduct {
            // A timed session goes on with what was left of its time.
            let remaining = session.target.map { max(1, Int((($0 - left.timeIntervalSince(session.start)) / 60).rounded(.up))) }
            if let next = try? store.startSession(tagID: session.tagID, targetMinutes: remaining, at: back) {
                notice.kind = .deducted
                notice.resumed = next.id
            }
        }
        watcher.splitNow()
        changed()
        runSessionTimer()
        sessionNotice = notice
        Notifier.post(title: notice.title, body: notice.detail)
    }

    /// Takes back what `cameBack` did: the time away counts after all.
    func undoSessionNotice() {
        guard let notice = sessionNotice else { return }
        sessionNotice = nil
        if let resumed = notice.resumed {
            _ = try? store.joinSessions(notice.session, resumed)
        } else if let session = sessions.first(where: { $0.id == notice.session && $0.device.isEmpty }) {
            // A timed session whose time is up by now ended when it was due.
            let due = session.target.map { session.start.addingTimeInterval($0) }
            _ = try? store.setSessionEnd(id: notice.session, to: due.flatMap { $0 <= Date() ? $0 : nil })
        }
        watcher.splitNow()
        changed()
        runSessionTimer()
    }

    func deleteSession(_ session: FocusSession) {
        guard let id = session.id else { return }
        if sessionNotice?.session == id || sessionNotice?.resumed == id { sessionNotice = nil }
        change(L("Delete Session"), note: L("Session deleted")) { try store.deleteSession(id: id) }
        if session.isRunning { watcher.splitNow() }
        runSessionTimer()
    }

    /// After a change that may have touched the running session.
    func sessionsChanged() {
        watcher.splitNow()
        runSessionTimer()
    }

    /// Ticks once a second while a session runs, and ends a timed session
    /// when its time is up.
    private func runSessionTimer() {
        clock = Date()
        guard running != nil else {
            sessionTimer?.invalidate()
            sessionTimer = nil
            return
        }
        guard sessionTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.clock = Date()
                // While the user is away the session is left for `cameBack`.
                if let session = self.running, let target = session.target, session.duration(at: self.clock) >= target,
                   !(self.pausesSessionsWhenAway && self.watcher.awaySince != nil) {
                    let name = self.tags.first { $0.id == session.tagID }?.displayName ?? ""
                    self.stopSession(at: session.start.addingTimeInterval(target))
                    Notifier.post(title: String(format: L("%@ session finished"), name),
                                  body: String(format: L("%@ done. Recording goes on as usual."), Fmt.duration(target)))
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        sessionTimer = timer
    }

    // MARK: Changes

    /// Makes a change that can be taken back. `note` is shown for a moment
    /// with a button that does so.
    @discardableResult
    func change(_ name: String, note: String? = nil, _ work: () throws -> Void) -> Bool {
        do {
            guard let made = try store.recordingChange(work) else { return false }
            undoStack.append(Change(name: name, change: made))
            // From here on undo is about this change, not about what was
            // typed in some field before it.
            NSApp.keyWindow?.makeFirstResponder(nil)
            if undoStack.count > 50 { undoStack.removeFirst() }
            redoStack = []
            changed()
            if let note { show(Toast(text: note, action: L("Undo")) { [weak self] in self?.undo() }) }
            return true
        } catch {
            changed()
            show(Toast(text: String(format: L("That did not work: %@"), error.localizedDescription)))
            return false
        }
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        takeBack(last) { redoStack.append($0) }
    }

    func redo() {
        guard let last = redoStack.popLast() else { return }
        takeBack(last) { undoStack.append($0) }
    }

    private func takeBack(_ last: Change, keep: (Change) -> Void) {
        toast = nil
        do {
            if let opposite = try store.revert(last.change) { keep(Change(name: last.name, change: opposite)) }
        } catch {
            show(Toast(text: String(format: L("That did not work: %@"), error.localizedDescription)))
        }
        changed()
        sessionsChanged()
        // A page may be showing something that is gone again.
        selectedIDs = selectedIDs.filter { id in events.contains { $0.id == id } }
    }

    /// Changes made before the database was replaced no longer apply.
    func forgetChanges() {
        undoStack = []
        redoStack = []
    }

    func show(_ toast: Toast) {
        toastTimer?.cancel()
        self.toast = toast
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (toast.action == nil ? 4 : 8), execute: work)
    }

    // MARK: Derived data
    //
    // The outline, the sessions and the lanes are worked out from the day's
    // events. Views ask for them on every redraw, so each answer is kept
    // until the events, the search text or the tag filter change.

    private var memo: [String: Any] = [:]

    private func remembered<T>(_ key: String, _ make: () -> T) -> T {
        if let known = memo[key] as? T { return known }
        let value = make()
        memo[key] = value
        return value
    }

    var dayReport: RangeReport {
        remembered("dayReport") { Analyzer.report(events, in: dayInterval, tagger: tagger, projects: projects) }
    }

    /// A second Mac for the demo, which arrives the way a real one does.
    private func addDemoMac() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trace-demo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let evening = Calendar.current.startOfDay(for: Date()).addingTimeInterval(21 * 3600)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              let other = try? EventStore() else { return }
        try? other.insert(DemoData.otherMac(now: evening))
        _ = try? SyncEngine(store: other, folder: folder, deviceID: "demo-mini", deviceName: "Mac mini").sync(now: evening)
        _ = try? SyncEngine(store: store, folder: folder, deviceID: "demo", deviceName: deviceName).sync(now: evening)
    }

    /// The day's events that pass the search text and tag filter.
    var filteredEvents: [ActivityEvent] {
        remembered("events") { events.filter(passesFilter) }
    }

    private func key(_ interval: DateInterval) -> String {
        "\(interval.start.timeIntervalSince1970)-\(interval.duration)"
    }

    /// The filtered events of the stretch picked, as stretches of one tag.
    var scopedBlocks: [Block] {
        let scope = scope
        return remembered("blocks-" + key(scope)) { Analyzer.blocks(filteredEvents, in: scope, tagger: tagger) }
    }

    /// Totals of the stretch picked, whatever the search and tag filter.
    var scopedSummary: DaySummary {
        guard let selection else { return summary }
        return remembered("summary-" + key(selection)) { Analyzer.summarize(events, in: selection, tagger: tagger) }
    }

    var scopedFocus: FocusSummary {
        guard let selection else { return focus }
        return remembered("focus-" + key(selection)) { Analyzer.focus(events, in: selection, tagger: tagger) }
    }

    func tree(_ mode: TreeMode, in interval: DateInterval) -> [TreeNode] {
        remembered("tree-\(mode)-" + key(interval)) {
            Analyzer.tree(filteredEvents, in: interval, tagger: tagger, mode: mode, projects: projects)
        }
    }

    /// The stretch picked as single stays, with what ran at the same time.
    var moments: [Moment] {
        let scope = scope
        return remembered("moments-" + key(scope)) { Analyzer.moments(filteredEvents, background: background, in: scope) }
    }

    /// The same for the whole day, whatever is searched for.
    var dayMoments: [Moment] {
        remembered("dayMoments") { Analyzer.moments(events, background: background, in: dayInterval) }
    }

    /// The apps in front on each Mac, this one first.
    var deviceRuns: [(device: String, runs: [AppRun])] {
        remembered("deviceRuns") {
            Dictionary(grouping: events, by: \.device).sorted { $0.key < $1.key }.map { device, own in
                (device, Analyzer.appRuns(own, in: dayInterval, tagger: tagger))
            }
        }
    }

    /// The apps used one after another, whatever the search and tag filter.
    func appRuns(in interval: DateInterval) -> [AppRun] {
        remembered("apps-" + key(interval)) {
            Analyzer.appRuns(events, in: interval, tagger: tagger, maxGap: interval == dayInterval ? 30 : 5)
        }
    }

    func gantt(_ grouping: GanttGrouping) -> Gantt {
        remembered("gantt-\(grouping)") {
            Analyzer.gantt(filteredEvents, background: background, in: dayInterval, tagger: tagger,
                           grouping: grouping, deviceName: { [weak self] in self?.deviceName(forDevice: $0) ?? $0 })
        }
    }

    private func reloadIfToday() {
        if isToday { reload() } else { checkGoals() }
    }

    /// Moves on to the new day at midnight if today was being shown, so
    /// "today" never keeps yesterday's total.
    private func followDay() {
        let now = Calendar.current.startOfDay(for: Date())
        if now != today {
            let followed = day == today
            today = now
            if followed {
                day = now
                return
            }
        }
        reloadIfToday()
    }

    func changed() {
        revision += 1
        reload()
    }

    func events(in range: DateInterval) -> [ActivityEvent] { reader(range) }

    /// Every stay on any day that the search text is found in, newest day first.
    func searchAllDays() async -> [(day: Date, moments: [Moment])] {
        let store = store, device = deviceFilter, text = query
        let (tag, kind, tagger) = (tagFilter, timelineKind, tagger)
        let found = await Task.detached(priority: .userInitiated) {
            let events = ((try? store.search(text, device: device)) ?? []).reversed()
            return Dictionary(grouping: events) { Calendar.current.startOfDay(for: $0.start) }
                .map { day, events in
                    // A stay past midnight belongs to the day it began.
                    (day: day, moments: Analyzer.moments(Array(events), in: DateInterval(start: day, duration: 2 * 86_400)))
                }
                .sorted { $0.day > $1.day }
        }.value
        return found.compactMap { day, moments in
            let kept = moments.filter { kind.includes($0) && (tag == nil || (tagger.primary(for: $0.main)?.id ?? 0) == tag) }
            return kept.isEmpty ? nil : (day, kept)
        }
    }

    /// Reads the records of the Macs being shown; can be used on any thread.
    var reader: @Sendable (DateInterval) -> [ActivityEvent] {
        let store = store, deviceFilter = deviceFilter, away = L("Away from the Mac")
        return { range in
            let all = ((try? store.events(from: range.start, to: range.end)) ?? []).map { event -> ActivityEvent in
                guard event.isOffline else { return event }
                var event = event
                event.appName = away
                return event
            }
            guard let deviceFilter else { return all }
            return all.filter { $0.device == deviceFilter }
        }
    }

    /// Name of the Mac an event was recorded on.
    func deviceName(for event: ActivityEvent) -> String {
        deviceName(forDevice: event.device)
    }

    func deviceName(forDevice id: String) -> String {
        id.isEmpty ? deviceName : (devices.first { $0.id == id }?.displayName ?? id)
    }

    /// Names another Mac on this Mac only.
    func renameDevice(_ device: SyncedDevice, to name: String) {
        try? store.renameDevice(id: device.id, to: name)
        devices = (try? store.devices()) ?? []
        memo.removeAll()
    }

    /// Whether `event` matches the search text and tag filter.
    func passesFilter(_ event: ActivityEvent) -> Bool {
        // The main tag, so the result adds up to the tag's total; 0 stands
        // for untagged, as in `TagTotal.id`.
        if let tagFilter, (tagger.primary(for: event)?.id ?? 0) != tagFilter { return false }
        if let activityFilter, !activityFilter.includes(event, projects: projects) { return false }
        return event.matchesSearch(query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Navigation

    /// A new drill-down should never inherit an unrelated filter or selection.
    func openDay(_ mode: DayMode = .summary, during interval: DateInterval? = nil) {
        query = ""
        activityFilter = nil
        tagFilter = nil
        selection = interval
        selectedIDs = []
        dayMode = mode
        pane = .day
    }

    /// Opens the records of the day at one of them.
    func showRecord(_ id: Int64, on date: Date? = nil) {
        if let date, !dayInterval.contains(date) { day = Calendar.current.startOfDay(for: date) }
        openDay(.records)
        selectedIDs = [id]
    }

    /// Opens the records behind a figure.
    func showRecords(filter: ActivityFilter) {
        let selection = selection
        openDay(.records, during: selection)
        activityFilter = filter
    }

    /// Opens the page of one tag.
    func showTagPage(_ id: Int64?) {
        tagSection = .tags
        openTag = id
        pane = .tags
    }

    /// Opens what no rule caught this week.
    func showUntagged() {
        ruleSection = .untagged
        pane = .rules
    }

    func showReport(_ period: ReportPeriod) {
        reportPeriod = period
        reportAnchor = day
        pane = .reports
    }

    // MARK: Reports and export

    func report(for range: DateInterval) -> RangeReport {
        Analyzer.report(events(in: range), in: range, tagger: tagger, projects: projects)
    }

    /// The part of `previous` that `range` can fairly be compared with; empty
    /// when Trace was not in use yet for all of it.
    func comparable(_ previous: DateInterval, with range: DateInterval) -> DateInterval {
        guard let first = (try? store.firstRecord()) ?? nil, first < previous.start + 86_400 else {
            return DateInterval(start: previous.start, duration: 0)
        }
        return Analyzer.comparable(previous, with: range, now: Date())
    }

    /// `previous` in whole; a period still running is compared with the same
    /// stretch of it.
    func review(for range: DateInterval, previous: DateInterval) -> PeriodReview {
        let previous = comparable(previous, with: range)
        return Analyzer.review(events(in: range), in: range, previous: events(in: previous), in: previous,
                        tagger: tagger, projects: projects)
    }

    /// Asks where to save, then writes every record in `range` as CSV.
    func exportCSV(_ range: DateInterval, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Trace \(name).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = Analyzer.csv(events(in: range), tagger: tagger)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func eraseAllRecords() {
        try? store.deleteAllEvents()
        forgetChanges()
        changed()
    }

    // MARK: Sync

    /// A "Trace" folder in iCloud Drive, when iCloud Drive is set up on this Mac.
    var iCloudFolder: URL? {
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: drive.path) else { return nil }
        return drive.appendingPathComponent("Trace", isDirectory: true)
    }

    func chooseSyncFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Use this folder")
        panel.directoryURL = iCloudFolder?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        enableSync(folder: url)
    }

    func enableSync(folder: URL) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            syncError = error.localizedDescription
            return
        }
        syncFolder = folder.path
        UserDefaults.standard.set(folder.path, forKey: "syncFolder")
        syncNow()
    }

    /// Stops syncing and forgets the other Macs' records here. The files in
    /// the folder stay, so turning sync on again brings everything back.
    func disableSync() {
        syncFolder = nil
        UserDefaults.standard.removeObject(forKey: "syncFolder")
        try? store.removeRemoteData()
        devices = []
        deviceFilter = nil
        lastSync = nil
        syncError = nil
        reload()
    }

    func syncNow() {
        guard !isDemo, !isSyncing, let path = syncFolder else { return }
        isSyncing = true
        let trimmed = deviceName.trimmingCharacters(in: .whitespaces)
        let (store, id, name) = (store, deviceID, trimmed.isEmpty ? (Host.current().localizedName ?? "Mac") : trimmed)
        DispatchQueue.global(qos: .utility).async {
            let outcome: Result<SyncEngine.Result, Error> = Result {
                try SyncEngine(store: store, folder: URL(fileURLWithPath: path, isDirectory: true),
                               deviceID: id, deviceName: name).sync()
            }
            DispatchQueue.main.async {
                self.isSyncing = false
                switch outcome {
                case .success(let result):
                    self.lastSync = Date()
                    self.syncError = nil
                    self.devices = (try? store.devices()) ?? []
                    if result.appliedTagging {
                        self.revision += 1
                        // Tags from the other Mac have replaced the ones that
                        // earlier changes were about.
                        self.forgetChanges()
                    }
                    if result.importedDays > 0 { self.calendarEpoch += 1 }
                    if result.importedDays > 0 || result.appliedTagging { self.reload() }
                case .failure(let error):
                    self.syncError = error.localizedDescription
                }
            }
        }
    }

    // MARK: Settings

    private func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Whether the calendar is on screen: switched on, or made up for the demo.
    var hasCalendar: Bool { isDemo || showsCalendar }

    // MARK: Calendar page

    /// The day, week, month or year around `calendarDate`.
    var calendarInterval: DateInterval {
        Calendar.current.dateInterval(of: calendarMode.component, for: calendarDate)
            ?? DateInterval(start: calendarDate, duration: 86_400)
    }

    var calendarShowsNow: Bool { calendarInterval.contains(Date()) }

    func shiftCalendar(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: calendarMode.component, value: delta, to: calendarDate) else { return }
        calendarDate = Calendar.current.startOfDay(for: next)
    }

    func calendarGoToToday() {
        calendarDate = Calendar.current.startOfDay(for: Date())
    }

    /// Opens one day on the Calendar page.
    func showCalendar(day: Date, mode: CalendarMode = .day) {
        calendarDate = Calendar.current.startOfDay(for: day)
        calendarMode = mode
    }

    /// Changes when what the Calendar page worked out no longer holds.
    private var calendarStamp: String { "\(revision)-\(calendarEpoch)-\(deviceFilter ?? "*")-\(showsCalendar)" }

    /// Keeps a result for `life` seconds, or until tags, rules or the Mac shown change.
    private func calendarRemembered<T>(_ key: String, life: TimeInterval, _ make: () -> T) -> T {
        let stamp = calendarStamp
        if stamp != calendarMemoStamp {
            calendarMemo.removeAll()
            calendarMemoStamp = stamp
        }
        if let known = calendarMemo[key], Date().timeIntervalSince(known.at) < life, let value = known.value as? T {
            return value
        }
        // Drop what has long gone stale, so that paging through years does not pile up.
        if calendarMemo.count > 400 {
            calendarMemo = calendarMemo.filter { Date().timeIntervalSince($0.value.at) < 600 }
        }
        let value = make()
        calendarMemo[key] = (Date(), value)
        return value
    }

    private static func key(_ interval: DateInterval) -> String {
        "\(interval.start.timeIntervalSince1970)-\(interval.end.timeIntervalSince1970)"
    }

    /// Calendar events that touch `interval`; none while the calendar is off.
    /// Kept until the calendars change, which the system reports.
    func calendarEntries(in interval: DateInterval) -> [CalendarEntry] {
        calendarRemembered("entries-" + Self.key(interval), life: 600) {
            if isDemo {
                var entries: [CalendarEntry] = []
                var day = Calendar.current.startOfDay(for: interval.start)
                while day < interval.end {
                    entries += DemoData.schedule(dayStarting: day)
                    day = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day + 86_400
                }
                return entries
            }
            return showsCalendar ? calendarReader.entries(in: interval) : []
        }
    }

    /// What was recorded on one day, as blocks of one tag each. A day that
    /// is over does not change; today is looked at again every half minute.
    func calendarBlocks(on day: DateInterval) -> [Block] {
        guard day.start <= Date() else { return [] }
        return calendarRemembered("blocks-" + Self.key(day), life: day.end > Date() ? 30 : 900) {
            Analyzer.blocks(events(in: day), in: day, tagger: tagger)
        }
    }

    /// Recorded time per day and tag over a longer stretch, by start of day.
    ///
    /// Worked out in the background a month at a time and kept, because a
    /// year of records takes too long to go through while a page is being
    /// drawn. Answers at once with what is known; the page is drawn again
    /// when the rest arrives.
    func calendarTotals(in interval: DateInterval) -> [Date: DayTotal] {
        let calendar = Calendar.current
        let stamp = calendarStamp
        var months: [DateInterval] = []
        var cursor = interval.start
        while cursor < interval.end, let month = calendar.dateInterval(of: .month, for: cursor) {
            months.append(month)
            cursor = month.end
        }
        var result: [Date: DayTotal] = [:]
        var missing: [DateInterval] = []
        let now = Date()
        for month in months where month.start <= now {
            let known = monthTotals[month.start]
            if let known { result.merge(known.days) { first, _ in first } }
            // Past months stay as they are; the running one goes stale.
            let fresh = known.map { $0.stamp == stamp && (month.end <= now ? true : now.timeIntervalSince($0.at) < 60) } ?? false
            if !fresh, !monthsLoading.contains(month.start) { missing.append(month) }
        }
        if let first = missing.first, let last = missing.last {
            let span = DateInterval(start: first.start, end: last.end)
            missing.forEach { monthsLoading.insert($0.start) }
            let store = store, tagger = tagger, device = deviceFilter
            Task.detached(priority: .userInitiated) { [weak self] in
                var events = (try? store.events(from: span.start, to: span.end)) ?? []
                if let device { events = events.filter { $0.device == device } }
                let totals = Analyzer.dayTotals(events, in: span, tagger: tagger)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    for month in missing {
                        self.monthsLoading.remove(month.start)
                        self.monthTotals[month.start] = (stamp, Date(), totals.filter { month.contains($0.key) })
                    }
                    if self.pane == .calendar { self.objectWillChange.send() }
                }
            }
        }
        return result
    }

    /// Time at the Mac during a stretch of one day, by tag and app.
    func calendarSummary(during interval: DateInterval) -> DaySummary {
        calendarRemembered("summary-" + Self.key(interval), life: 60) {
            Analyzer.summarize(events(in: interval), in: interval, tagger: tagger)
        }
    }

    /// Shows what was recorded during a stretch of time, on the Timeline page.
    func showTimeline(during interval: DateInterval) {
        let start = Calendar.current.startOfDay(for: interval.start)
        guard start <= Calendar.current.startOfDay(for: Date()) else { return }
        if day != start { day = start }
        openDay(during: interval)
    }

    private func watchCalendar() {
        calendarReader.onChange = { [weak self] in
            MainActor.assumeIsolated {
                // Changes arrive in bursts while a calendar syncs.
                guard let self, self.showsCalendar else { return }
                self.calendarEpoch += 1
                self.calendarReload?.cancel()
                let work = DispatchWorkItem { [weak self] in self?.reload() }
                self.calendarReload = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
            }
        }
    }

    /// Turning it on asks macOS for access the first time. Events are read
    /// for the day on screen and are not stored.
    func setShowsCalendar(_ on: Bool) {
        guard !isDemo else { return }
        guard on else {
            showsCalendar = false
            calendarDenied = false
            UserDefaults.standard.set(false, forKey: "showsCalendar")
            reload()
            return
        }
        Task { @MainActor in
            let granted = await calendarReader.requestAccess()
            showsCalendar = granted
            calendarDenied = !granted
            UserDefaults.standard.set(granted, forKey: "showsCalendar")
            reload()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Trace: launch at login failed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: "onboarded")
        showsOnboarding = false
        // One sheet has to be gone before the next can come up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.showsTour = true }
    }

    func finishTour() {
        UserDefaults.standard.set(true, forKey: "tourSeen")
        showsTour = false
    }

    func revealDatabase() {
        guard let databaseURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([databaseURL])
    }
}

/// A change the user made, under the name the Edit menu gives it.
struct Change {
    let name: String
    let change: StoreChange
}

/// A short note at the foot of the window.
struct Toast: Identifiable {
    let id = UUID()
    var text: String
    var action: String?
    var perform: () -> Void = {}
}

/// A rule on its way to being saved.
struct RuleDraft: Identifiable {
    let id = UUID()
    /// The rule being changed; nil for a new one.
    var ruleID: Int64?
    var tagID: Int64?
    var conditions = [RuleCondition(field: .app, op: .contains, value: "")]
}

/// What is known about newer versions.
enum UpdateState: Equatable {
    case unknown, checking, current, failed
    case available(version: String, page: URL)
}

/// What Trace did to a session because the user was away.
struct SessionNotice: Equatable {
    enum Kind { case deducted, ended }
    var kind: Kind
    var tagName: String
    var left: Date
    var back: Date
    /// The session that was running when the user left.
    var session: Int64
    /// The session that carries on from the return, when time was deducted.
    var resumed: Int64?

    var title: String {
        switch kind {
        case .deducted: return String(format: L("Away %@ – %@"), Fmt.time(left), Fmt.time(back))
        case .ended: return String(format: L("%@ session ended at %@"), tagName, Fmt.time(left))
        }
    }

    var detail: String {
        switch kind {
        case .deducted:
            return String(format: L("%@ left out of the %@ session, which goes on."), Fmt.duration(back.timeIntervalSince(left)), tagName)
        case .ended:
            return L("You were away for a long time, so it ended when you left.")
        }
    }

    var undoTitle: String { kind == .deducted ? L("Count that time") : L("Resume session") }
}
