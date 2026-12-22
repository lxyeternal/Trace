import SwiftUI
import TraceCore

/// Every automatic rule in the order it is tried, and what no rule caught.
struct RulesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var stats = TagWeekStats()
    @State private var search = ""

    var body: some View {
        let needle = search.trimmingCharacters(in: .whitespaces)
        Page(scrollKey: model.ruleSection) {
            PageHeader(title: L("Rules")) {
                if model.ruleSection == .all { SearchField(text: $search, placeholder: L("Search rules"), width: 150) }
                Segmented(options: [(RuleSection.all, L("All rules")),
                                    (.untagged, stats.looseTotal >= 60 ? L("Untagged") + " · " + Fmt.duration(stats.looseTotal) : L("Untagged"))],
                          selection: $model.ruleSection)
                Button { model.ruleDraft = RuleDraft() } label: { Label(L("New rule"), systemImage: "plus") }.buttonStyle(.trProminent)
            }
        } content: {
            switch model.ruleSection {
            case .all:
                let groups = model.tags.map { tag in
                    (tag: tag, rules: model.rules.filter { $0.tagID == tag.id && matches($0, tag, needle) })
                }.filter { !$0.rules.isEmpty }
                if groups.isEmpty {
                    Card { EmptyState(title: needle.isEmpty ? L("No rules yet") : L("No matching rules"), note: "", symbol: "wand.and.stars").frame(minHeight: 220) }
                }
                ForEach(groups, id: \.tag.id) { RuleGroup(tag: $0.tag, rules: $0.rules, stats: stats) }
            case .untagged:
                UntaggedSection(stats: stats)
            }
        }
        .task(id: model.revision) {
            let loaded = await TagWeekStats.load(model)
            if !Task.isCancelled { stats = loaded }
        }
    }

    private func matches(_ rule: Rule, _ tag: Tag, _ needle: String) -> Bool {
        needle.isEmpty || rule.sentence.localizedCaseInsensitiveContains(needle) || tag.displayName.localizedCaseInsensitiveContains(needle)
    }
}

private struct RuleGroup: View {
    @EnvironmentObject private var model: AppModel
    let tag: Tag
    let rules: [Rule]
    let stats: TagWeekStats

    var body: some View {
        let total = rules.reduce(0) { $0 + (stats.hits[$1.id ?? 0] ?? 0) }
        Card(padding: EdgeInsets(top: 12, leading: 20, bottom: 6, trailing: 12)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Button { model.showTagPage(tag.id) } label: {
                        HStack(spacing: 8) {
                            Swatch(tag, size: 11, round: true)
                            Text(tag.displayName).font(TypeScale.heading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Edit tag…"))
                    Text("\(rules.count)").foregroundStyle(Theme.muted).accessibilityLabel(String(format: L("%d rules"), rules.count))
                    Spacer(minLength: 8)
                    if total > 0 { Text(String(format: L("%d matches this week"), total)).foregroundStyle(Theme.muted) }
                    IconButton(symbol: "arrow.up", label: String(format: L("Raise priority of “%@”"), tag.displayName)) { model.moveTag(tag, by: -1) }
                        .disabled(tag.id == model.tags.first?.id)
                    IconButton(symbol: "arrow.down", label: String(format: L("Lower priority of “%@”"), tag.displayName)) { model.moveTag(tag, by: 1) }
                        .disabled(tag.id == model.tags.last?.id)
                    IconButton(symbol: "plus", label: L("New rule")) { model.ruleDraft = RuleDraft(tagID: tag.id) }
                }
                .padding(.trailing, 8)
                .padding(.bottom, 8)
                ForEach(rules) { rule in
                    Hairline().padding(.trailing, 8)
                    RuleRow(rule: rule, hits: stats.hits[rule.id ?? 0] ?? 0)
                }
            }
        }
    }
}
