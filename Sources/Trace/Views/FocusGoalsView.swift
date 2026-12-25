import SwiftUI
import TraceCore

extension TagRole {
    var title: String {
        switch self {
        case .focus: return L("Focus")
        case .neutral: return L("Neutral")
        case .distraction: return L("Distraction")
        }
    }
}

extension Goal {
    /// "at least 4h", "at most 1h", "at least 10h a week".
    var summary: String {
        let amount = period == .week ? String(format: L("%@ a week"), Fmt.duration(seconds)) : Fmt.duration(seconds)
        return String(format: kind == .atLeast ? L("at least %@") : L("at most %@"), amount)
    }
}

// MARK: Goals

/// Goals of the day and the week as progress rings, with the day's streak.
struct GoalsCard: View {
    @EnvironmentObject private var model: AppModel
    /// As tall as the card beside it, each goal a tile with its ring on top.
    var fills = false
    @State private var editing: Tag?
    @State private var adding = false

    private var goals: [(goal: Goal, tag: Tag)] {
        model.goals.compactMap { goal in model.tags.first { $0.id == goal.tagID }.map { (goal, $0) } }
    }

    var body: some View {
        let goals = goals
        Card(padding: fills ? .hv(22, 20) : .hv(18, 16)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(L("Goals")).font(TypeScale.heading)
                    Spacer(minLength: 0)
                    if !(fills && goals.isEmpty) { addButton(goals.isEmpty ? L("Set a goal") : L("Add goal")).buttonStyle(.trLink) }
                }
                if !goals.isEmpty {
                    EvenRows(spacing: 10, fills: fills) {
                        ForEach(goals, id: \.goal) { goal, tag in tile(goal, tag) }
                    }
                } else if fills {
                    VStack(spacing: 14) {
                        Image(systemName: "target").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.muted)
                        addButton(L("Set a goal")).buttonStyle(.trBordered)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        }
    }

    private func addButton(_ title: String) -> some View {
        Button(title) { adding = true }
            .popover(isPresented: $adding) { GoalEditor(tag: nil) { adding = false }.environmentObject(model) }
    }

    private func tile(_ goal: Goal, _ tag: Tag) -> some View {
        Button { editing = tag } label: {
            GoalRing(goal: goal, tag: tag, upright: fills)
                .padding(.hv(12, fills ? 14 : 9))
                .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: fills ? .center : .leading)
                .background(Theme.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(RowFeedback(radius: 12))
        .popover(isPresented: Binding(get: { editing?.id == tag.id }, set: { if !$0 { editing = nil } })) {
            GoalEditor(tag: tag) { editing = nil }.environmentObject(model)
        }
    }
}

private struct GoalRing: View {
    @EnvironmentObject private var model: AppModel
    let goal: Goal
    let tag: Tag
    var upright = false

    var body: some View {
        let spent = model.spent(on: goal)
        let fraction = min(spent / max(goal.seconds, 1), 1)
        let over = goal.kind == .atMost && spent > goal.seconds
        let done = goal.kind == .atLeast && spent >= goal.seconds
        let near = goal.alert(at: spent) == .nearLimit
        let color = over ? Theme.warning : Palette.color(tag)
        let streak = model.streak(for: goal)
        let size: CGFloat = upright ? 72 : 40
        let layout = upright ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            ZStack {
                Circle().stroke(Palette.color(tag).opacity(0.16), lineWidth: size * 0.14)
                Circle().trim(from: 0, to: fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: size * 0.14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if done || over {
                    Image(systemName: done ? "checkmark" : "exclamationmark")
                        .font(.system(size: size * 0.3, weight: .bold)).foregroundStyle(color)
                } else {
                    Text("\(Int((fraction * 100).rounded()))%").font(.system(size: max(10, size * 0.22), weight: .bold))
                }
            }
            .frame(width: size, height: size)
            VStack(alignment: upright ? .center : .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tag.displayName).fontWeight(.semibold)
                    if streak >= 2 {
                        HStack(spacing: 2) {
                            Image(systemName: "flame.fill").font(.system(size: 10))
                            Text("\(streak)").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Theme.warning)
                        .help(String(format: L("%d days in a row"), streak))
                        .accessibilityElement()
                        .accessibilityLabel(String(format: L("%d days in a row"), streak))
                    }
                }
                Text(spent > 0 ? "\(Fmt.duration(spent)) / \(goal.summary)" : goal.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(over ? Theme.warning : Theme.muted)
                if near {
                    Text(String(format: L("%@ left"), Fmt.duration(goal.seconds - spent)))
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.warning)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .contentShape(Rectangle())
        .help(L("Click to change this goal"))
        .accessibilityElement(children: .combine)
    }
}

/// Sets, changes or removes the goal of a tag.
struct GoalEditor: View {
    @EnvironmentObject private var model: AppModel
    /// The tag whose goal is edited, or nil to pick one.
    let tag: Tag?
    let done: () -> Void

    @State private var tagID: Int64?
    @State private var kind: Goal.Kind = .atLeast
    @State private var period: Goal.Period = .day
    @State private var minutes = 120

    private var chosen: Tag? { tag ?? model.tags.first { $0.id == tagID } }
    private var existing: Goal? { model.goals.first { $0.tagID == chosen?.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Goal")).font(.system(size: 14, weight: .semibold))
            if tag == nil {
                Picker(L("Tag"), selection: $tagID) {
                    ForEach(model.tags.filter(\.enabled)) { tag in Text(tag.displayName).tag(tag.id) }
                }
            } else if let tag {
                HStack(spacing: 6) {
                    Swatch(tag, size: 10, round: true)
                    Text(tag.displayName).fontWeight(.semibold)
                }
            }
            Picker(L("Period"), selection: $period) {
                Text(L("Each day")).tag(Goal.Period.day)
                Text(L("Each week")).tag(Goal.Period.week)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Picker(L("At least or at most"), selection: $kind) {
                Text(L("At least")).tag(Goal.Kind.atLeast)
                Text(L("At most")).tag(Goal.Kind.atMost)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            DurationWheels(minutes: $minutes, maxHours: period == .week ? 7 * 16 : 16)
                .padding(.vertical, 2)
                .onChange(of: period) { if period == .day { minutes = min(minutes, 16 * 60) } }
            HStack {
                if existing != nil {
                    Button(L("Remove goal"), role: .destructive) {
                        if let chosen { model.removeGoal(for: chosen) }
                        done()
                    }
                }
                Spacer()
                Button(L("Cancel"), action: done)
                Button(L("Save")) {
                    if let chosen { model.setGoal(for: chosen, kind: kind, minutes: minutes, period: period) }
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen == nil || minutes == 0)
            }
        }
        .padding(16)
        .frame(width: 280)
        .onAppear {
            if tagID == nil {
                tagID = tag?.id ?? model.tags.first { tag in tag.enabled && !model.goals.contains { $0.tagID == tag.id } }?.id
            }
            load()
        }
        .onChange(of: tagID) { load() }
    }

    private func load() {
        guard let existing else { return }
        kind = existing.kind
        period = existing.period
        minutes = existing.minutes
    }
}

// MARK: Focus

/// How focused the day was: deep work, switching, and what interrupted.
struct FocusCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let focus = model.focus
        let scale = DayScale(day: model.day, first: model.summary.first, last: model.summary.last)
        let hours = Array(scale.hours.lowerBound..<scale.hours.upperBound)
        let peak = max(focus.switchesByHour.values.max() ?? 0, 1)
        Card {
            VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: L("How focused the day was"), note: L("Deep work: 25 minutes or more of focus work in one go"))
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    stat(L("Deep work"), Fmt.duration(focus.deepSeconds),
                         focus.deepCount == 0 ? L("none yet")
                         : String(format: L("%1$d stretches, longest %2$@"), focus.deepCount, Fmt.duration(focus.longestDeep)))
                    stat(L("Share of the day"), "\(Int((focus.deepShare * 100).rounded()))%", "")
                        .help(L("of tracked time"))
                    stat(L("Distraction"), Fmt.duration(focus.distractionSeconds), "")
                        .help(L("on distraction tags"))
                }
                Hairline()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("App switches per hour")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        Spacer()
                        Text(String(format: L("%d in all"), focus.switches)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(hours, id: \.self) { hour in
                            let count = focus.switchesByHour[hour] ?? 0
                            VStack(spacing: 3) {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(count == 0 ? Theme.fill : Theme.brand.opacity(0.35 + 0.65 * Double(count) / Double(peak)))
                                    .frame(height: max(3, 36 * CGFloat(count) / CGFloat(peak)))
                                Text(hour % 2 == 0 ? String(format: "%02d", hour) : " ")
                                    .font(.system(size: 10)).foregroundStyle(Theme.muted).fixedSize()
                            }
                            .frame(maxWidth: .infinity)
                            .help("\(String(format: "%02d:00", hour)) · \(count)")
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(String(format: "%02d:00", hour))
                            .accessibilityValue("\(count)")
                        }
                    }
                    .frame(height: 52, alignment: .bottom)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(L("App switches per hour"))
                }
                if !focus.interrupters.isEmpty {
                    Hairline()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("What pulled you out of focus")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        ForEach(focus.interrupters.prefix(3)) { item in
                            HStack(spacing: 8) {
                                AppIcon(bundleID: item.bundleID, size: 18)
                                Text(item.appName).lineLimit(1)
                                Spacer()
                                Text(String(format: L("%d times"), item.count)).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
            }
            }
        }
    }

    private func stat(_ title: String, _ value: String, _ note: String) -> some View {
        Stat(title: title, value: value, detail: note)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
