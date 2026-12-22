import SwiftUI
import TraceCore

/// Everything the user can change. Each of these can be undone.
extension AppModel {
    // MARK: Records

    /// Whether a record can be corrected here. Another Mac's would come back
    /// as it was at the next sync.
    func canEdit(_ event: ActivityEvent) -> Bool { event.isLocal && event.layer == Layer.front.rawValue }

    /// The picked records, oldest first.
    var selectedEvents: [ActivityEvent] { events.filter { $0.id.map(selectedIDs.contains) ?? false } }

    func delete(_ picked: [ActivityEvent]) {
        let ids = picked.filter(canEdit).compactMap(\.id)
        guard !ids.isEmpty else { return }
        change(ids.count == 1 ? L("Delete Record") : L("Delete Records"),
               note: ids.count == 1 ? L("Record deleted") : String(format: L("%d records deleted"), ids.count)) {
            try store.deleteEvents(ids: ids)
        }
        selectedIDs.subtract(ids)
    }

    /// Makes `tag` the tag of these records.
    func retag(_ picked: [ActivityEvent], as tag: Tag) {
        guard let tagID = tag.id, !picked.isEmpty else { return }
        change(L("Change Tag"), note: picked.count == 1 ? nil : String(format: L("%1$d records are %2$@ now"), picked.count, tag.displayName)) {
            try store.retagEvents(ids: picked.compactMap(\.id), tagID: tagID)
        }
        offerRule(for: picked, tag: tag)
    }

    /// Puts `tag` on one record by hand, beside the tags it has.
    func addTag(_ tag: Tag, to event: ActivityEvent) {
        guard let eventID = event.id, let tagID = tag.id else { return }
        change(L("Add Tag")) { try store.setManualTag(eventID: eventID, tagID: tagID) }
        offerRule(for: [event], tag: tag)
    }

    /// Takes `tag` off one record: a hand-added tag is forgotten, an
    /// automatic one is hidden for this record only.
    func removeTag(_ tag: Tag, from event: ActivityEvent) {
        guard let eventID = event.id, let tagID = tag.id else { return }
        change(L("Remove Tag")) {
            if tagger.isManual(tag, for: event) {
                try store.clearManualTag(eventID: eventID, tagID: tagID)
            } else {
                try store.setManualTag(eventID: eventID, tagID: tagID, removed: true)
            }
        }
    }

    /// Back to the tags the rules give.
    func clearTags(of picked: [ActivityEvent]) {
        change(L("Reset Tags")) { try store.clearManualTags(eventIDs: picked.compactMap(\.id)) }
    }

    func hasManualTag(_ event: ActivityEvent) -> Bool { tagger.manualTag(for: event) != nil }

    func setTime(of event: ActivityEvent, start: Date, end: Date) {
        guard let id = event.id, canEdit(event), start < end else { return }
        change(L("Change Time")) { try store.setEventTime(id: id, start: start, end: end) }
    }

    func split(_ event: ActivityEvent, at moment: Date) {
        guard let id = event.id, canEdit(event) else { return }
        change(L("Split Record"), note: L("Record split in two")) { try store.splitEvent(id: id, at: moment) }
    }

    /// Whether these records follow each other, so that they can become one.
    func canMerge(_ picked: [ActivityEvent]) -> Bool {
        guard picked.count > 1, picked.allSatisfy(canEdit), let start = picked.map(\.start).min(),
              let end = picked.map(\.end).max() else { return false }
        let ids = Set(picked.compactMap(\.id))
        return !events.contains { event in
            event.isLocal && event.duration > 0 && event.start < end && event.end > start && !(event.id.map(ids.contains) ?? false)
        }
    }

    func merge(_ picked: [ActivityEvent]) {
        guard canMerge(picked) else { return }
        var kept: Int64?
        change(L("Merge Records"), note: L("Records merged")) { kept = try store.mergeEvents(ids: picked.compactMap(\.id)) }
        if let kept { selectedIDs = [kept] }
    }

    // MARK: A stretch of the day

    /// Whether the stretch can be edited: it is this Mac's and has begun.
    func canEdit(_ stretch: DateInterval) -> Bool { (deviceFilter ?? "").isEmpty && stretch.start < latest }

    func retag(_ stretch: DateInterval, as tag: Tag) {
        guard let tagID = tag.id, canEdit(stretch) else { return }
        change(L("Change Tag"), note: String(format: L("%1$@ – %2$@ is %3$@ now"), Fmt.time(stretch.start), Fmt.time(stretch.end), tag.displayName)) {
            try store.retag(from: stretch.start, to: min(stretch.end, latest), tagID: tagID)
        }
    }

    func erase(_ stretch: DateInterval) {
        guard canEdit(stretch) else { return }
        change(L("Delete Records"), note: String(format: L("%1$@ – %2$@ deleted"), Fmt.time(stretch.start), Fmt.time(stretch.end))) {
            try store.erase(from: stretch.start, to: stretch.end)
        }
        selection = nil
    }

    /// Writes down what was done away from the Mac.
    func logOffline(_ stretch: DateInterval, title: String, tag: Tag?) {
        let end = min(stretch.end, latest)
        guard stretch.start < end else { return }
        var added = 0
        change(L("Log Time Away"), note: String(format: L("%1$@ – %2$@ written down"), Fmt.time(stretch.start), Fmt.time(end))) {
            added = try store.addOffline(from: stretch.start, to: end, title: title, tagID: tag?.id).count
        }
        if added == 0 { show(Toast(text: L("Everything in that time is recorded already."))) }
        if let awayQuestion, awayQuestion.intersects(stretch) { self.awayQuestion = nil }
    }

    func renameOffline(_ event: ActivityEvent, to title: String) {
        guard let id = event.id, title != event.title else { return }
        change(L("Rename")) { try store.setOfflineTitle(id: id, title: title) }
    }

    /// Asks what was done while the user was gone: long enough to matter,
    /// short enough not to be the night.
    func ask(left: Date, back: Date) {
        let away = back.timeIntervalSince(left)
        guard asksAfterAway, !isDemo, away >= 600, away <= 5 * 3600, Calendar.current.isDate(left, inSameDayAs: back) else { return }
        awayQuestion = DateInterval(start: left, end: back)
    }

    // MARK: Tags

    func setTag(_ tag: Tag, enabled: Bool) {
        guard let id = tag.id else { return }
        change(enabled ? L("Turn On Tag") : L("Turn Off Tag")) { try store.setTagEnabled(id: id, enabled: enabled) }
    }

    /// A new tag carried by these apps and sites.
    @discardableResult
    func addTag(name: String, colorIndex: Int, apps: Set<String>, sites: Set<String>) -> Int64? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var id: Int64?
        change(L("New Tag")) {
            id = try store.addTag(name: trimmed, colorIndex: colorIndex).id
            if let id { try store.setSources(tagID: id, apps: apps, sites: sites) }
        }
        return id
    }

    /// Names a tag, by language.
    func renameTag(_ tag: Tag, to names: [(language: String, name: String)]) {
        guard let id = tag.id, !names.isEmpty else { return }
        change(L("Rename Tag")) {
            for (language, name) in names {
                try store.renameTag(id: id, to: name, language: language,
                                    presetName: tag.isPreset ? L10n.translate(tag.name, to: language) : nil)
            }
        }
    }

    func setColor(_ index: Int, for tag: Tag) {
        guard let id = tag.id, index != tag.colorIndex else { return }
        change(L("Change Colour")) { try store.setTagColor(id: id, colorIndex: index) }
    }

    func setSources(for tag: Tag, apps: Set<String>, sites: Set<String>) {
        guard let id = tag.id else { return }
        change(L("Change Rules")) { try store.setSources(tagID: id, apps: apps, sites: sites) }
    }

    /// Counts what was done on this Mac in `period` as a session of `tag`,
    /// after the fact.
    func addPastSession(_ period: DateInterval, as tag: Tag) {
        let end = min(period.end, latest)
        guard let id = tag.id, period.start < end else { return }
        change(L("Add Session"), note: L("Session added")) { _ = try store.addSession(tagID: id, from: period.start, to: end) }
        sessionNotice = nil
        sessionsChanged()
    }

    func deleteTag(_ tag: Tag) {
        guard let id = tag.id else { return }
        change(L("Delete Tag"), note: String(format: L("%@ deleted"), tag.displayName)) { try store.deleteTag(id: id) }
        if openTag == id { openTag = nil }
        if tagFilter == id { tagFilter = nil }
    }

    func setRole(_ role: TagRole, for tag: Tag) {
        guard let id = tag.id, role != tag.role else { return }
        change(L("Change Tag")) { try store.setTagRole(id: id, role: role) }
    }

    func moveTag(_ tag: Tag, by delta: Int) {
        guard let id = tag.id else { return }
        change(L("Change Order")) { try store.moveTag(id: id, by: delta) }
    }

    func setGoal(for tag: Tag, kind: Goal.Kind, minutes: Int, period: Goal.Period) {
        guard let id = tag.id else { return }
        change(L("Set Goal")) { try store.setGoal(tagID: id, kind: kind, minutes: minutes, period: period) }
        // The moment notifications start to make sense.
        if notifiesGoals, !isDemo { Notifier.prepare() }
    }

    func removeGoal(for tag: Tag) {
        guard let id = tag.id else { return }
        change(L("Remove Goal"), note: L("Goal removed")) { try store.removeGoal(tagID: id) }
    }

    // MARK: Rules

    func save(_ draft: RuleDraft) {
        guard let tagID = draft.tagID else { return }
        change(draft.ruleID == nil ? L("New Rule") : L("Change Rule")) {
            _ = try store.saveRule(id: draft.ruleID, tagID: tagID, conditions: draft.conditions)
        }
    }

    func deleteRule(_ rule: Rule) {
        guard let id = rule.id else { return }
        change(L("Delete Rule"), note: L("Rule deleted")) { try store.deleteRule(id: id) }
    }

    /// The rule that would catch what this record is about.
    func draft(for event: ActivityEvent, tag: Tag?) -> RuleDraft {
        let condition: RuleCondition
        if let host = event.host {
            condition = RuleCondition(field: .url, op: .contains, value: host)
        } else if let path = event.path, !path.isEmpty {
            condition = RuleCondition(field: .path, op: .hasPrefix, value: (path as NSString).deletingLastPathComponent)
        } else {
            condition = RuleCondition(field: .app, op: .equals, value: event.bundleID)
        }
        return RuleDraft(tagID: tag?.id, conditions: [condition])
    }

    /// Records of the last thirty days, to try rules on.
    func recentEvents() -> [ActivityEvent] { events(in: recentInterval) }

    var recentInterval: DateInterval {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        return DateInterval(start: end - 31 * 86_400, end: end)
    }

    /// After the same app or site has been given the same tag by hand a few
    /// times, offers to do it from now on.
    private func offerRule(for picked: [ActivityEvent], tag: Tag) {
        guard let first = picked.first, picked.allSatisfy({ $0.bundleID == first.bundleID && $0.host == first.host }) else { return }
        let value = first.host ?? first.bundleID
        guard let found = Analyzer.suggestions(recentEvents(), tagger: tagger)
            .first(where: { $0.tag.id == tag.id && $0.condition.value == value }) else { return }
        show(Toast(text: String(format: L("%1$@ was tagged %2$@ by hand %3$d times."), found.label, tag.displayName, found.count),
                   action: L("Make it a rule")) { [weak self] in
            self?.ruleDraft = RuleDraft(tagID: found.tag.id, conditions: [found.condition])
        })
    }

    // MARK: Projects

    func renameProject(_ id: String, to name: String) {
        change(L("Rename Project")) { try store.renameProject(id: id, to: name) }
        fixProjectFilter(id)
    }

    func mergeProject(_ id: String, into target: String?) {
        change(target == nil ? L("Separate Project") : L("Merge Projects"),
               note: target.map { String(format: L("Counted as %@ from now on"), projects.named(id: $0).name) }) {
            try store.mergeProject(id: id, into: target)
        }
        fixProjectFilter(id)
    }

    func setProject(_ id: String?, forSite site: String) {
        let site = SourcePicker.clean(site)
        guard !site.isEmpty else { return }
        change(id == nil ? L("Remove Site") : L("Add Site")) { try store.setProject(id, forSite: site) }
    }

    func addProject(named name: String) {
        change(L("New Project")) { _ = try store.addProject(name: name) }
    }

    private func fixProjectFilter(_ id: String) {
        guard case .project(id, _) = activityFilter else { return }
        let project = projects.named(id: id)
        activityFilter = .project(project.id, project.name)
    }
}
