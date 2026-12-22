import SwiftUI
import TraceCore

/// Every automatic rule in matching order, and the activity no rule caught.
struct RulesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var hits: [Int64: Int] = [:]
    @State private var loose: [LooseItem] = []
    @State private var showsForm = false

    var body: some View {
        let order = Dictionary(uniqueKeysWithValues: model.tags.enumerated().map { ($0.element.id ?? 0, $0.offset) })
        let rules = model.rules.sorted { (order[$0.tagID] ?? 0, $0.id ?? 0) < (order[$1.tagID] ?? 0, $1.id ?? 0) }
        Page {
            PageHeader(title: L("Rules"),
                       hint: L("Matching activity is tagged automatically; rules are checked from top to bottom")) {
                Button { showsForm = true } label: {
                    Label(L("New rule"), systemImage: "plus")
                }.buttonStyle(.trProminent)
            }
        } content: {
            Fold(spacing: 36) {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(model.tags.filter { tag in rules.contains { $0.tagID == tag.id } }) { tag in
                        group(tag, rules.filter { $0.tagID == tag.id })
                    }
                    Text(L("Activity that matches no rule stays untagged. You can tag single records by hand in the timeline."))
                        .font(TypeScale.caption)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                untagged.column(min: 280, max: 340)
            }
        }
        .sheet(isPresented: $showsForm, onDismiss: { model.ruleDraft = nil }) {
            NewRuleForm { showsForm = false }.environmentObject(model)
        }
        .task(id: model.revision) { load() }
    }

    private func group(_ tag: Tag, _ rules: [Rule]) -> some View {
        let total = rules.reduce(0) { $0 + (hits[$1.id ?? 0] ?? 0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Swatch(tag, size: 10, round: true)
                Text(tag.displayName).font(TypeScale.heading)
                Text(String(format: L("%d rules"), rules.count)).font(TypeScale.caption).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                if total > 0 {
                    Text(String(format: L("%d matches this week"), total))
                        .font(TypeScale.caption).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                    if index > 0 { Hairline().padding(.leading, 14) }
                    RuleRow(rule: rule, tag: tag, hits: hits[rule.id ?? 0] ?? 0)
                }
            }
            .padding(.horizontal, 4)
            .raised(radius: 12)
        }
    }

    private var untagged: some View {
        Shelf(title: L("Untagged activity"), note: looseNote) {
            if loose.isEmpty {
                Label(L("Nothing to do here."), systemImage: "checkmark.circle")
                    .font(TypeScale.caption).foregroundStyle(Theme.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(loose.prefix(8).enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Hairline() }
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                Text(Fmt.duration(item.seconds)).font(TypeScale.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 8)
                            Button(L("Create rule")) {
                                model.ruleDraft = (item.field, item.value)
                                showsForm = true
                            }
                            .buttonStyle(TRButtonStyle(kind: .bordered, height: 26))
                        }
                        .padding(.vertical, 9)
                    }
                }
            }
        }
    }

    private var looseNote: String {
        let total = loose.reduce(0) { $0 + $1.seconds }
        return total > 0 ? String(format: L("%@ this week has no tag yet"), Fmt.duration(total))
                         : L("Everything this week has a tag")
    }

    private func load() {
        let week = model.weekInterval
        let events = model.events(in: week)
        var counts: [Int64: Int] = [:]
        for rule in model.rules {
            guard let id = rule.id else { continue }
            counts[id] = events.reduce(0) { $0 + (rule.matches($1) ? 1 : 0) }
        }
        hits = counts
        loose = Analyzer.untagged(events, in: week, tagger: model.tagger)
    }
}

private struct RuleRow: View {
    @EnvironmentObject private var model: AppModel
    let rule: Rule
    let tag: Tag?
    let hits: Int
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Text(rule.field.displayName)
                .font(TypeScale.caption)
                .foregroundStyle(Theme.muted)
                .frame(width: 64, alignment: .leading)
                .lineLimit(1)
            Text(rule.op.displayName).font(TypeScale.caption).foregroundStyle(Theme.muted).fixedSize()
            Text(rule.shortValue).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .layoutPriority(1)
                .help(rule.value)
            Spacer(minLength: 8)
            Text(hits > 0 ? String(format: L("%d this week"), hits) : "–")
                .font(TypeScale.caption).monospacedDigit()
                .foregroundStyle(hits > 0 ? Theme.muted : Theme.faint)
                .fixedSize()
                .help(String(format: L("%d matches this week"), hits))
            Button { model.deleteRule(rule) } label: {
                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0)
            .help(L("Delete rule"))
            .accessibilityLabel(L("Delete rule"))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .background(hovering ? Theme.hover : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            if let tag {
                Button(String(format: L("Raise priority of “%@”"), tag.displayName)) { model.moveTag(tag, by: -1) }
                Button(String(format: L("Lower priority of “%@”"), tag.displayName)) { model.moveTag(tag, by: 1) }
                Divider()
            }
            Button(L("Delete rule"), role: .destructive) { model.deleteRule(rule) }
        }
    }
}

struct NewRuleForm: View {
    @EnvironmentObject private var model: AppModel
    let done: () -> Void
    @State private var field: RuleField = .app
    @State private var op: RuleOp = .contains
    @State private var value = ""
    @State private var tagID: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("New rule")).font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text(L("When")).font(TypeScale.caption).foregroundStyle(Theme.muted)
                RuleFields(field: $field, op: $op, value: $value, onSubmit: save)
            }
            Picker(L("Tag"), selection: $tagID) {
                ForEach(model.tags) { tag in Text(tag.displayName).tag(tag.id) }
            }
            HStack {
                Spacer()
                Button(L("Cancel"), action: done).keyboardShortcut(.cancelAction)
                Button(L("Save"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(value.trimmingCharacters(in: .whitespaces).isEmpty || tagID == nil)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear(perform: prefill)
    }

    private func prefill() {
        if tagID == nil { tagID = model.tags.first?.id }
        if let draft = model.ruleDraft {
            field = draft.field
            op = draft.field == .app ? .equals : .contains
            value = draft.value
        }
    }

    private func save() {
        guard let tag = model.tags.first(where: { $0.id == tagID }),
              !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.addRule(to: tag, field: field, op: op, value: value)
        value = ""
        done()
    }
}
