import SwiftUI
import TraceCore

/// What the time counts as right now, and every other thing it could count
/// as, one click each. "Automatic" leaves it to the rules.
struct StateBar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var watcher: ActivityWatcher
    @State private var minutes: Int?
    @State private var adding = false
    @State private var editing = false

    private let lengths: [Int?] = [nil, 25, 50, 60, 120]

    var body: some View {
        let counting = model.running == nil ? model.countingNow(in: model.events) : nil
        HStack(alignment: .top, spacing: 12) {
            FlowLayout(spacing: 6) {
                automatic(counting?.automatic)
                ForEach(model.tags.filter(\.enabled)) { tag in
                    let isOn = model.running?.tagID == tag.id
                    TagChoice(tag: tag, isOn: isOn, counts: counting?.tag?.id == tag.id ? counting?.source : nil) {
                        if isOn { model.stopSession() } else { model.startSession(tag, minutes: minutes) }
                    }
                    .help(isOn ? L("Stop Session") : String(format: L("Start %@"), tag.displayName))
                }
                IconButton(symbol: "plus", label: L("New tag")) { adding = true }
                    .popover(isPresented: $adding, arrowEdge: .bottom) { NewTagForm { adding = false }.environmentObject(model) }
                IconButton(symbol: "pencil", label: L("Edit tags")) { editing = true }
                    .popover(isPresented: $editing, arrowEdge: .bottom) { TagsEditor().environmentObject(model) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let session = model.running {
                HStack(spacing: 6) {
                    Text(Fmt.clock(session.target.map { $0 - session.duration(at: model.clock) } ?? session.duration(at: model.clock)))
                        .font(TypeScale.figure)
                    IconButton(symbol: "stop.fill", label: L("Stop Session")) { model.stopSession() }
                }
                .fixedSize()
            } else {
                Picker(L("For how long"), selection: $minutes) {
                    ForEach(lengths, id: \.self) { length in
                        Text(length.map { Fmt.duration(TimeInterval($0 * 60)) } ?? L("Until I stop")).tag(length)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .frame(height: 28)
                .help(L("For how long"))
            }
        }
    }

    private func automatic(_ current: Tag?) -> some View {
        let isOn = model.running == nil
        return Button { if !isOn { model.stopSession() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "wand.and.stars").font(.system(size: 11, weight: .semibold))
                Text(current.map { L("Automatic") + " · " + $0.displayName } ?? L("Automatic")).fontWeight(isOn ? .semibold : .regular)
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(isOn ? Theme.soft : Theme.fill, in: Capsule())
            .overlay(Capsule(style: .circular).strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L("Tags follow the rules"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The colours a tag can have.
struct ColorDots: View {
    let selected: Int
    let pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Palette.colors.indices, id: \.self) { index in
                Button { pick(index) } label: {
                    Circle().fill(Palette.color(index)).frame(width: 24, height: 24)
                        .overlay { if selected == index { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                }
                .buttonStyle(.plain)
                .help(Theme.paletteNames[index])
                .accessibilityLabel(Theme.paletteNames[index])
                .accessibilityAddTraits(selected == index ? .isSelected : [])
            }
        }
    }
}

/// A tag's name in a field; saved with Return, or when the field goes away.
private struct TagNameField: View {
    @EnvironmentObject private var model: AppModel
    let tag: Tag
    @State private var name = ""

    var body: some View {
        TextField(L("Name"), text: $name)
            .textFieldStyle(.roundedBorder)
            .onSubmit(save)
            .onAppear { name = tag.displayName }
            .onDisappear(perform: save)
    }

    private func save() {
        let new = name.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, let now = model.tags.first(where: { $0.id == tag.id }), new != now.displayName else { return }
        model.renameTag(now, to: [(L10n.code, new)])
    }
}

/// Everything about one tag that is changed often, right where it is seen.
struct TagQuickEditor: View {
    @EnvironmentObject private var model: AppModel
    let tagID: Int64
    let done: () -> Void
    @State private var editsGoal = false

    var body: some View {
        if let tag = model.tags.first(where: { $0.id == tagID }) {
            VStack(alignment: .leading, spacing: 14) {
                TagNameField(tag: tag).controlSize(.large)
                ColorDots(selected: tag.colorIndex) { model.setColor($0, for: tag) }
                HStack(spacing: 8) {
                    Button { editsGoal = true } label: {
                        Label(model.goals.first { $0.tagID == tagID }?.summary ?? L("Set goal"), systemImage: "target")
                    }
                    .buttonStyle(.trBordered)
                    .popover(isPresented: $editsGoal) { GoalEditor(tag: tag) { editsGoal = false }.environmentObject(model) }
                    Button { done(); model.showTagPage(tagID) } label: { Label(L("Rules"), systemImage: "wand.and.stars") }
                        .buttonStyle(.trBordered)
                    if !tag.isPreset {
                        IconButton(symbol: "trash", label: L("Delete tag")) { done(); model.deleteTag(tag) }
                    }
                }
            }
            .padding(16)
            .frame(minWidth: 280)
        }
    }
}

/// All tags at once: names, colours, on or off, new ones.
private struct TagsEditor: View {
    @EnvironmentObject private var model: AppModel
    @State private var coloring: Int64?
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.tags) { tag in
                HStack(spacing: 10) {
                    Button { coloring = tag.id } label: {
                        Circle().fill(Palette.color(tag)).frame(width: 20, height: 20).padding(2).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Change colour"))
                    .accessibilityLabel(L("Change colour"))
                    .popover(isPresented: Binding(get: { coloring == tag.id }, set: { if !$0 { coloring = nil } })) {
                        ColorDots(selected: tag.colorIndex) { model.setColor($0, for: tag); coloring = nil }.padding(14)
                    }
                    TagNameField(tag: tag).frame(width: 170)
                    Toggle(L("Use this tag"), isOn: Binding(get: { tag.enabled }, set: { model.setTag(tag, enabled: $0) }))
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().help(L("Use this tag"))
                }
            }
            Button { adding = true } label: { Label(L("New tag"), systemImage: "plus") }
                .buttonStyle(.trLink).padding(.top, 4)
                .popover(isPresented: $adding) { NewTagForm { adding = false }.environmentObject(model) }
        }
        .padding(16)
    }
}
