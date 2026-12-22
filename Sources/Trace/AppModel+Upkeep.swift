import AppKit
import SwiftUI
import TraceCore
import UniformTypeIdentifiers

/// What Trace looks after by itself: goals, copies of the database, and new
/// versions if it is asked to.
extension AppModel {
    // MARK: Goals

    /// Tells the user, once, when a goal is met or a limit is about to be
    /// used up. Always about today, whatever day is on screen.
    func checkGoals() {
        guard !isDemo, notifiesGoals, !goals.isEmpty else { return }
        let now = Date(), calendar = Calendar.current
        guard now.timeIntervalSince(lastGoalCheck) >= 30 else { return }
        lastGoalCheck = now
        guard let today = calendar.dateInterval(of: .day, for: now), let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return }

        func seconds(in range: DateInterval) -> [Int64: TimeInterval] {
            let events = (try? store.events(from: range.start, to: range.end)) ?? []
            return Dictionary(uniqueKeysWithValues: Analyzer.summarize(events, in: range, tagger: tagger).byTag.map { ($0.id, $0.seconds) })
        }
        let daily = goals.contains { $0.period == .day } ? seconds(in: today) : [:]
        let weekly = goals.contains { $0.period == .week } ? seconds(in: week) : [:]
        let dayKey = SyncEngine.dayKey(today.start), weekKey = "w" + SyncEngine.dayKey(week.start)
        var told = Set(UserDefaults.standard.stringArray(forKey: "goalAlerts") ?? [])
            .filter { $0.hasPrefix(dayKey) || $0.hasPrefix(weekKey) }
        for goal in goals {
            let spent = (goal.period == .day ? daily : weekly)[goal.tagID] ?? 0
            guard let alert = goal.alert(at: spent), let tag = tags.first(where: { $0.id == goal.tagID }) else { continue }
            let key = "\(goal.period == .day ? dayKey : weekKey)/\(goal.tagID)/\(goal.minutes)/\(alert.rawValue)"
            guard told.insert(key).inserted else { continue }
            switch alert {
            case .reached:
                Notifier.post(title: String(format: L("%@: goal met"), tag.displayName),
                              body: String(format: goal.period == .day ? L("%@ today.") : L("%@ this week."), Fmt.duration(spent)))
            case .nearLimit:
                Notifier.post(title: String(format: L("%1$@: %2$@ left"), tag.displayName, Fmt.duration(goal.seconds - spent)),
                              body: String(format: L("Your limit is %@."), Fmt.duration(goal.seconds)))
            case .overLimit:
                Notifier.post(title: String(format: L("%@: limit used up"), tag.displayName),
                              body: String(format: L("You wanted to stay under %@."), Fmt.duration(goal.seconds)))
            }
        }
        UserDefaults.standard.set(told.sorted(), forKey: "goalAlerts")
    }

    // MARK: Copies of the database

    var backupFolder: URL? { databaseURL?.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true) }

    /// The weekly copies, newest first.
    private var weeklyBackups: [(url: URL, date: Date)] {
        guard let backupFolder else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: backupFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("trace-") && $0.pathExtension == "sqlite" }
            .compactMap { url in
                (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { (url, $0) }
            }
            .sorted { $0.date > $1.date }
    }

    var newestBackup: Date? { weeklyBackups.first?.date }

    /// Copies the database when the last copy is a week old, and keeps three.
    func backUpIfDue() {
        guard !isDemo, backsUp, let backupFolder else { return }
        if let lastBackup = newestBackup, Date().timeIntervalSince(lastBackup) < 7 * 86_400 { return }
        let file = backupFolder.appendingPathComponent("trace-\(SyncEngine.dayKey(Date())).sqlite")
        let store = store
        DispatchQueue.global(qos: .utility).async {
            let worked = (try? store.backup(to: file)) != nil
            DispatchQueue.main.async {
                guard worked else { return }
                for old in self.weeklyBackups.dropFirst(3) { try? FileManager.default.removeItem(at: old.url) }
                self.lastBackup = self.newestBackup
            }
        }
    }

    /// Asks where to put a copy of everything.
    func saveBackup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Trace \(SyncEngine.dayKey(Date())).sqlite"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.backup(to: url)
            show(Toast(text: L("Backup saved"), action: L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) })
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Asks for a copy and puts it in place of what is here now, which is
    /// itself copied first.
    func restoreBackup() {
        guard !isDemo else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "sqlite") ?? .data]
        panel.directoryURL = backupFolder
        panel.prompt = L("Choose")
        panel.message = L("Choose a backup made by Trace.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let found = try EventStore.inspectBackup(at: url)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("Replace everything in Trace with this backup?")
            let span = found.first.flatMap { first in found.last.map { "\(Fmt.date(first)) – \(Fmt.date($0))" } } ?? ""
            alert.informativeText = Fmt.records(found.records) + (span.isEmpty ? "" : " · " + span) + "\n\n"
                + L("What is here now, tags and rules included, is saved as a backup first.")
            alert.addButton(withTitle: L("Replace"))
            alert.addButton(withTitle: L("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if let backupFolder { try store.backup(to: backupFolder.appendingPathComponent("before-restore.sqlite")) }
            try store.restore(from: url)
            forgetChanges()
            selection = nil
            changed()
            sessionsChanged()
            show(Toast(text: L("Backup restored")))
        } catch BackupError.notTrace {
            complain(L("This file is not a Trace backup."))
        } catch BackupError.newer {
            complain(L("This backup comes from a newer version of Trace. Update Trace first."))
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func complain(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.addButton(withTitle: L("OK"))
        alert.runModal()
    }

    // MARK: New versions

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// Asks GitHub for the newest release. Sends nothing about the user or
    /// this Mac, and runs only when the user asked for it.
    func lookForUpdate() {
        guard update != .checking, let url = URL(string: "https://api.github.com/repos/lxyeternal/Trace/releases/latest") else { return }
        update = .checking
        Task { @MainActor in
            struct Release: Decodable { let tag_name: String; let html_url: URL }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Trace", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let release = try? JSONDecoder().decode(Release.self, from: data) else {
                update = .failed
                return
            }
            let version = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            let isNewer = version.compare(Self.version, options: .numeric) == .orderedDescending
            // The page is opened in a browser, so it has to be the real one.
            update = isNewer && release.html_url.scheme == "https" && release.html_url.host == "github.com"
                ? .available(version: version, page: release.html_url) : .current
        }
    }

    // MARK: From anywhere

    /// A key combination was pressed, in whatever app.
    func perform(_ action: GlobalAction) {
        switch action {
        case .open:
            AppDelegate.shared?.showMain()
        case .session:
            if let running {
                let name = tags.first { $0.id == running.tagID }?.displayName ?? ""
                stopSession()
                Notifier.post(title: String(format: L("%@ session stopped"), name), body: Fmt.duration(running.duration(at: Date())))
            } else if let tag = sessions.filter({ $0.device.isEmpty }).max(by: { $0.start < $1.start })
                .flatMap({ last in tags.first { $0.id == last.tagID && $0.enabled } }) ?? tags.first(where: { $0.enabled && $0.role == .focus }) {
                startSession(tag, minutes: nil)
                Notifier.post(title: String(format: L("%@ session started"), tag.displayName), body: L("Press the shortcut again to stop."))
            }
        }
    }

    // MARK: Links

    /// `trace://start?tag=Study&minutes=25`, `trace://stop`,
    /// `trace://log` and `trace://open/<page>`, for Shortcuts and scripts.
    func open(_ url: URL) {
        guard url.scheme == "trace" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        switch url.host {
        case "start":
            guard let wanted = value("tag"), let tag = tag(named: wanted) else { return }
            startSession(tag, minutes: value("minutes").flatMap(Int.init).flatMap { (1...1440).contains($0) ? $0 : nil })
        case "stop":
            if running != nil { stopSession() }
        case "log":
            AppDelegate.shared?.showMain()
            openLog()
        case "open":
            if let page = Pane(rawValue: url.lastPathComponent) { pane = page }
            AppDelegate.shared?.showMain()
        default:
            break
        }
    }

    func tag(named name: String) -> Tag? {
        tags.first { tag in
            tag.enabled && ([tag.displayName, tag.key ?? ""] + tag.allNames).contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    /// Opens the form for time away, with the likeliest stretch filled in.
    func openLog() {
        let now = min(latest, dayInterval.end)
        if pane != .timeline { pane = .day }
        offlineDraft = awayQuestion ?? selection ?? gaps.last
            ?? DateInterval(start: max(dayInterval.start, now - 3600), end: max(now, dayInterval.start + 60))
    }
}
