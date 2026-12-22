import SwiftUI
import TraceCore

/// Tags with the rules that apply them, and projects.
struct TagsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var stats = TagWeekStats()
    @State private var showsForm = false

    var body: some View {
        Page(scrollKey: model.tagSection) {
            PageHeader(title: L("Tags")) {
                Segmented(options: [(TagSection.tags, L("Tags")), (.projects, L("Projects"))], selection: $model.tagSection)
                Button { showsForm = true } label: { Label(L("New tag"), systemImage: "plus") }.buttonStyle(.trProminent)
            }
        } content: {
            switch model.tagSection {
            case .tags:
                let open = model.tags.first { $0.id == model.openTag } ?? model.tags.first
                Fold {
                    TagList(stats: stats, open: open).column(width: 300)
                    if let open { TagDetail(tag: open, stats: stats).id(open.id) }
                }
            case .projects:
                ProjectsSection()
            }
        }
        .sheet(isPresented: $showsForm) { NewTagForm { showsForm = false }.environmentObject(model) }
        .task(id: model.revision) {
            let loaded = await TagWeekStats.load(model)
            if !Task.isCancelled { stats = loaded }
        }
    }
}

/// What the week says about tags and their rules.
struct TagWeekStats {
    var seconds: [Int64: TimeInterval] = [:]
    /// Time per tag for each day of the week.
    var days: [Int64: [Date: TimeInterval]] = [:]
    /// How many records each rule matched.
    var hits: [Int64: Int] = [:]
    var loose: [LooseItem] = []
    var suggestions: [Analyzer.RuleSuggestion] = []
    var looseTotal: TimeInterval { loose.reduce(0) { $0 + $1.seconds } }

    /// Reads a month of records, so it is done away from the main thread.
    @MainActor static func load(_ model: AppModel) async -> TagWeekStats {
        let week = model.weekInterval, month = model.recentInterval
        let tagger = model.tagger, rules = model.rules, read = model.reader
        return await Task.detached(priority: .userInitiated) {
            var stats = TagWeekStats()
            let calendar = Calendar.current
            let events = read(week)
            for event in events {
                guard let id = tagger.primary(for: event)?.id else { continue }
                let seconds = Analyzer.clipped(event, to: week)
                stats.seconds[id, default: 0] += seconds
                stats.days[id, default: [:]][calendar.startOfDay(for: max(event.start, week.start)), default: 0] += seconds
            }
            // The same app, page and title come back all the time; try each once.
            let kinds = Dictionary(events.map { (Kind($0), (event: $0, count: 1)) }) { ($0.event, $0.count + $1.count) }.values
            for rule in rules {
                guard let id = rule.id else { continue }
                stats.hits[id] = kinds.reduce(0) { $0 + (rule.matches($1.event) ? $1.count : 0) }
            }
            stats.loose = Analyzer.untagged(events, in: week, tagger: tagger)
            stats.suggestions = Analyzer.suggestions(read(month), tagger: tagger)
            return stats
        }.value
    }

    /// Everything a rule looks at.
    private struct Kind: Hashable {
        let bundleID: String, appName: String, title: String
        let category: String?, path: String?, url: String?
        init(_ event: ActivityEvent) {
            (bundleID, appName, title) = (event.bundleID, event.appName, event.title)
            (category, path, url) = (event.category, event.path, event.url)
        }
    }
}

// MARK: List

private struct TagList: View {
    @EnvironmentObject private var model: AppModel
    let stats: TagWeekStats
    let open: Tag?

    var body: some View {
        Card(padding: EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8)) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.tags) { tag in row(tag) }
            }
        }
    }

    private func row(_ tag: Tag) -> some View {
        let isOn = tag.id == open?.id
        return Button { model.openTag = tag.id } label: {
            HStack(spacing: 10) {
                Swatch(tag, size: 11, round: true)
                Text(tag.displayName).fontWeight(isOn ? .semibold : .medium).lineLimit(1)
                Spacer(minLength: 8)
                let seconds = stats.seconds[tag.id ?? 0] ?? 0
                Text(tag.enabled ? (seconds > 0 ? Fmt.duration(seconds) : "–") : L("Off"))
                    .font(TypeScale.caption).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(isOn ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(tag.enabled ? 1 : 0.6)
        }
        .buttonStyle(RowFeedback(radius: 9))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .contextMenu {
            Button(L("Move up")) { model.moveTag(tag, by: -1) }.disabled(tag.id == model.tags.first?.id)
            Button(L("Move down")) { model.moveTag(tag, by: 1) }.disabled(tag.id == model.tags.last?.id)
        }
    }
}

// MARK: Detail

private struct TagDetail: View {
    @EnvironmentObject private var model: AppModel
    let tag: Tag
    let stats: TagWeekStats
    @State private var editsGoal = false
    @State private var editsSources = false
    @State private var picksColor = false
    @State private var renames = false
    @State private var showsAll = false

    private var rules: [Rule] { model.rules.filter { $0.tagID == tag.id } }
    private var goal: Goal? { model.goals.first { $0.tagID == tag.id } }

    var body: some View {
        VStack(spacing: 20) {
            Card { about }
            Card(padding: EdgeInsets(top: 18, leading: 20, bottom: 12, trailing: 12)) { ruleList }
        }
        .sheet(isPresented: $editsSources) { TagSourcesSheet(tag: tag).environmentObject(model) }
        .sheet(isPresented: $renames) { TagNameEditor(tag: tag).environmentObject(model) }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Button { picksColor = true } label: {
                    Circle().fill(Palette.color(tag)).frame(width: 26, height: 26).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L("Change colour"))
                .accessibilityLabel(L("Change colour"))
                .popover(isPresented: $picksColor, arrowEdge: .bottom) { colors }
                Text(tag.displayName).font(.system(size: 20, weight: .bold)).lineLimit(1)
                IconButton(symbol: "pencil", label: L("Rename…")) { renames = true }
                Spacer(minLength: 8)
                Toggle(L("Use this tag"), isOn: Binding(get: { tag.enabled }, set: { model.setTag(tag, enabled: $0) }))
                    .toggleStyle(.switch).controlSize(.small)
                Menu {
                    Button(L("Move up")) { model.moveTag(tag, by: -1) }.disabled(tag.id == model.tags.first?.id)
                    Button(L("Move down")) { model.moveTag(tag, by: 1) }.disabled(tag.id == model.tags.last?.id)
                    if !tag.isPreset {
                        Divider()
                        Button(L("Delete tag"), role: .destructive) { model.deleteTag(tag) }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.muted)
                        .frame(width: 28, height: 28).background(Theme.fill, in: Circle()).contentShape(Circle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("More"))
            }
            HStack(alignment: .bottom, spacing: 24) {
                Stat(title: L("This week"), value: Fmt.duration(stats.seconds[tag.id ?? 0] ?? 0), detail: "").fixedSize()
                week
            }
            Hairline()
            VStack(alignment: .leading, spacing: 12) {
                row(L("Counts as")) {
                    Segmented(options: TagRole.allCases.map { ($0, $0.title) },
                              selection: Binding(get: { tag.role }, set: { model.setRole($0, for: tag) }))
                        .controlSize(.regular)
                        .help(L("How this tag counts when judging focus"))
                }
                row(L("Goal")) {
                    Button { editsGoal = true } label: { Label(goal?.summary ?? L("Set goal"), systemImage: "target") }
                        .buttonStyle(TRButtonStyle(kind: .bordered, height: 28))
                        .popover(isPresented: $editsGoal) { GoalEditor(tag: tag) { editsGoal = false }.environmentObject(model) }
                }
            }
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title).foregroundStyle(Theme.muted).frame(width: 72, alignment: .leading)
            content()
        }
    }

    private var colors: some View {
        ColorDots(selected: tag.colorIndex) { model.setColor($0, for: tag); picksColor = false }.padding(14)
    }

    /// The days of the week, one bar each.
    private var week: some View {
        let start = model.weekInterval.start, calendar = Calendar.current
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let values = stats.days[tag.id ?? 0] ?? [:]
        let peak = max(values.values.max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(days, id: \.self) { day in
                let seconds = values[day] ?? 0
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(seconds > 0 ? Palette.color(tag) : Theme.fill)
                        .frame(width: 22, height: max(3, 40 * seconds / peak))
                    Text(Fmt.weekday(day)).font(TypeScale.micro).foregroundStyle(Theme.muted)
                }
                .help("\(Fmt.day(day)) · \(Fmt.duration(seconds))")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Fmt.day(day))
                .accessibilityValue(Fmt.duration(seconds))
            }
        }
        .frame(height: 60, alignment: .bottom)
    }

    private var ruleList: some View {
        let all = rules
        let used = all.filter { (stats.hits[$0.id ?? 0] ?? 0) > 0 }
        // Presets bring dozens of rules; the ones that did something matter.
        let folds = all.count > 8 && used.count < all.count
        let shown = folds && !showsAll ? used : all
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(L("Applied automatically to")).font(TypeScale.heading)
                Spacer(minLength: 8)
                Button(L("Apps and sites…")) { editsSources = true }.buttonStyle(.trBordered)
                Button { model.ruleDraft = RuleDraft(tagID: tag.id) } label: { Label(L("New rule"), systemImage: "plus") }
                    .buttonStyle(.trBordered)
            }
            .padding(.trailing, 8)
            .padding(.bottom, 10)
            if all.isEmpty {
                Text(L("No rules. This tag is used by hand and in sessions only.")).foregroundStyle(Theme.muted).padding(.vertical, 10)
            } else if shown.isEmpty {
                Text(L("None of its rules matched anything this week.")).foregroundStyle(Theme.muted).padding(.vertical, 10)
            }
            ForEach(shown) { rule in
                Hairline().padding(.trailing, 8)
                RuleRow(rule: rule, hits: stats.hits[rule.id ?? 0] ?? 0)
            }
            if folds {
                Hairline().padding(.trailing, 8)
                Button(showsAll ? L("Show only those used this week") : String(format: L("Show all %d rules"), all.count)) { showsAll.toggle() }
                    .buttonStyle(.trLink).padding(.vertical, 10)
            }
        }
    }
}

struct RuleRow: View {
    @EnvironmentObject private var model: AppModel
    let rule: Rule
    let hits: Int
    @State private var hovering = false

    private func edit() { model.ruleDraft = RuleDraft(ruleID: rule.id, tagID: rule.tagID, conditions: rule.conditions) }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: edit) {
                HStack(spacing: 10) {
                    if rule.field == .app, rule.op == .equals { AppIcon(bundleID: rule.value, size: 18) }
                    else { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 18) }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(rule.conditions.enumerated()), id: \.offset) { index, condition in
                            HStack(spacing: 5) {
                                Text((index > 0 ? L("and") + " " : "") + condition.field.displayName + " " + condition.op.displayName)
                                    .foregroundStyle(Theme.muted).fixedSize()
                                Text(condition.shortValue).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    Text(hits > 0 ? String(format: L("%d this week"), hits) : "–")
                        .font(TypeScale.caption).foregroundStyle(Theme.muted).fixedSize()
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(rule.sentence)
            IconButton(symbol: "trash", label: L("Delete rule")) { model.deleteRule(rule) }.opacity(hovering ? 1 : 0)
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L("Change rule…"), action: edit)
            Button(L("Delete rule"), role: .destructive) { model.deleteRule(rule) }
        }
    }

    private var symbol: String {
        switch rule.field {
        case .app: return "app"
        case .category: return "square.grid.2x2"
        case .path: return "folder"
        case .url: return "globe"
        case .title: return "macwindow"
        }
    }
}

// MARK: Untagged

/// What no rule caught this week, and rules worth making.
struct UntaggedSection: View {
    @EnvironmentObject private var model: AppModel
    let stats: TagWeekStats

    var body: some View {
        if !stats.suggestions.isEmpty {
            Card(padding: EdgeInsets(top: 18, leading: 20, bottom: 12, trailing: 20)) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L("You keep tagging these by hand")).font(TypeScale.heading).padding(.bottom, 10)
                    ForEach(stats.suggestions) { item in
                        Hairline()
                        HStack(spacing: 10) {
                            Swatch(item.tag, size: 10, round: true)
                            Text(String(format: L("%1$@ was tagged %2$@ by hand %3$d times."), item.label, item.tag.displayName, item.count))
                            Spacer(minLength: 8)
                            Button(L("Make it a rule")) { model.ruleDraft = RuleDraft(tagID: item.tag.id, conditions: [item.condition]) }
                                .buttonStyle(TRButtonStyle(kind: .bordered, height: 28))
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
        }
        Card(padding: EdgeInsets(top: 18, leading: 20, bottom: 12, trailing: 20)) {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("Without a tag this week")).font(TypeScale.heading).padding(.bottom, 10)
                if stats.loose.isEmpty {
                    Label(L("Everything this week has a tag"), systemImage: "checkmark.circle").foregroundStyle(Theme.muted).padding(.vertical, 12)
                }
                ForEach(stats.loose.prefix(20)) { item in
                    Hairline()
                    HStack(spacing: 12) {
                        if item.field == .app { AppIcon(bundleID: item.value, size: 22) }
                        else { Image(systemName: "globe").foregroundStyle(Theme.muted).frame(width: 22) }
                        Text(item.label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(Fmt.duration(item.seconds)).foregroundStyle(Theme.muted)
                        Menu {
                            ForEach(model.tags.filter(\.enabled)) { tag in
                                Button(tag.displayName) { model.save(draft(item, tag)) }
                            }
                            Divider()
                            Button(L("Make a rule…")) { model.ruleDraft = draft(item, nil) }
                        } label: { Text(L("Choose tag")).padding(.horizontal, 10) }
                        .fixedSize()
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private func draft(_ item: LooseItem, _ tag: Tag?) -> RuleDraft {
        RuleDraft(tagID: tag?.id, conditions: [RuleCondition(field: item.field, op: item.field == .app ? .equals : .contains, value: item.value)])
    }
}

struct NewTagForm: View {
    @EnvironmentObject private var model: AppModel
    var done: () -> Void = {}
    @State private var name = ""
    @State private var colorIndex = 6
    @State private var apps: Set<String> = []
    @State private var sites: [String] = []
    @State private var picks = false
    @FocusState private var nameFocused: Bool

    private var chosen: String {
        if apps.isEmpty && sites.isEmpty { return L("Choose apps and sites…") }
        var parts: [String] = []
        if !apps.isEmpty { parts.append(String(format: L("%d apps"), apps.count)) }
        if !sites.isEmpty { parts.append(String(format: L("%d sites"), sites.count)) }
        return parts.joined(separator: L(", "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(L("New tag"), systemImage: "tag.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Theme.ink, Palette.color(colorIndex))
            labeled(L("Name")) {
                TextField(L("e.g. Meetings"), text: $name)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($nameFocused)
            }
            labeled(L("Colour")) {
                HStack(spacing: 10) {
                    ForEach(Palette.colors.indices, id: \.self) { index in
                        Button { colorIndex = index } label: {
                            Circle().fill(Palette.color(index)).frame(width: 23, height: 23)
                                .overlay {
                                    if colorIndex == index {
                                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                    }
                                }
                                .padding(3)
                                .overlay(Circle().strokeBorder(colorIndex == index ? Palette.color(index) : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .help(Theme.paletteNames[index])
                        .accessibilityLabel(Theme.paletteNames[index])
                        .accessibilityAddTraits(colorIndex == index ? .isSelected : [])
                    }
                }
            }
            labeled(L("Applied automatically to")) {
                Button { picks = true } label: {
                    Label(chosen, systemImage: "square.grid.2x2")
                }
                .buttonStyle(.trBordered)
                .popover(isPresented: $picks) {
                    VStack(alignment: .trailing, spacing: 14) {
                        SourcePicker(apps: $apps, sites: $sites)
                        Button(L("Done")) { picks = false }.buttonStyle(.trProminent)
                    }
                    .padding(18)
                    .frame(width: 440)
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel"), action: done).keyboardShortcut(.cancelAction)
                Button(L("Save")) {
                    if let id = model.addTag(name: name, colorIndex: colorIndex, apps: apps, sites: Set(sites)) { model.openTag = id }
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 432)
        .onAppear { nameFocused = true }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            content()
        }
    }
}

/// A tag's name in each language Trace speaks. The language on screen comes
/// first; the others are optional and fall back to it, or for a preset to
/// its own translation.
struct TagNameEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let tag: Tag
    @State private var names: [String: String] = [:]

    private var languages: [(code: String, name: String)] {
        L10n.languages.sorted { ($0.code == L10n.code ? 0 : 1) < ($1.code == L10n.code ? 0 : 1) }
    }

    /// What a language shows when its field is left empty.
    private func fallback(_ code: String) -> String {
        if tag.isPreset { return L10n.translate(tag.name, to: code) }
        let here = names[L10n.code]?.trimmingCharacters(in: .whitespaces) ?? ""
        return here.isEmpty ? tag.name : here
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Rename tag")).font(.system(size: 17, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(languages, id: \.code) { language in
                    HStack(spacing: 12) {
                        Text(language.name)
                            .foregroundStyle(language.code == L10n.code ? Theme.ink : Theme.muted)
                            .frame(width: 76, alignment: .leading)
                        TextField(fallback(language.code), text: Binding(
                            get: { names[language.code] ?? "" },
                            set: { names[language.code] = $0 }))
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) { save(); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 400)
        .onAppear {
            for language in L10n.languages {
                names[language.code] = tag.name(in: language.code) ?? (language.code == L10n.code ? tag.displayName : "")
            }
        }
    }

    private func save() {
        // The language on screen first: for a custom tag it may become the
        // name every other language falls back to.
        let changes = languages.compactMap { language -> (language: String, name: String)? in
            let new = (names[language.code] ?? "").trimmingCharacters(in: .whitespaces)
            let old = tag.name(in: language.code) ?? (language.code == L10n.code ? tag.displayName : "")
            return new == old ? nil : (language.code, new)
        }
        model.renameTag(tag, to: changes)
    }
}
