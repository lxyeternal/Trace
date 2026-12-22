import SwiftUI
import TraceCore

/// Sessions, goals and how focused the day was, in one place.
struct FocusView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Page {
            DayHeader { EmptyView() }
        } content: {
            Fold {
                SessionCard().column(width: 380)
                GoalsCard(fills: true)
            }
            // Both cards are as tall as the taller one.
            .fixedSize(horizontal: false, vertical: true)
            SessionListCard()
            FocusCard()
        }
    }
}

/// Picks a tag and a length, and starts.
struct SessionStarter: View {
    @EnvironmentObject private var model: AppModel
    /// Called once the session runs.
    var started: () -> Void = {}
    @State private var tagID: Int64?
    @State private var minutes: Int?

    private let lengths: [Int?] = [nil, 25, 50, 60, 120]

    var body: some View {
        let tags = model.tags.filter(\.enabled)
        // Most people come back to the same kind of work.
        let usual = model.daySessions.last?.tagID ?? tags.first { $0.role == .focus }?.id
        let chosen = tags.first { $0.id == (tagID ?? usual) } ?? tags.first
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Start a session")).font(TypeScale.heading)
            FlowLayout(spacing: 6) {
                ForEach(tags) { tag in TagChoice(tag: tag, isOn: tag.id == chosen?.id) { tagID = tag.id } }
            }
            FlowLayout(spacing: 6) {
                ForEach(lengths, id: \.self) { length in
                    let isOn = length == minutes
                    Button { minutes = length } label: {
                        Text(length.map { Fmt.duration(TimeInterval($0 * 60)) } ?? L("Until I stop"))
                            .fontWeight(isOn ? .semibold : .regular)
                            .padding(.horizontal, 11).frame(height: 28)
                            .background(isOn ? Theme.soft : Theme.fill, in: Capsule())
                            .overlay(Capsule(style: .circular).strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 1.5))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            Button {
                guard let chosen else { return }
                model.startSession(chosen, minutes: minutes)
                started()
            } label: {
                Label(String(format: L("Start %@"), chosen?.displayName ?? ""), systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(TRButtonStyle(kind: .prominent, height: 36))
            .keyboardShortcut(.defaultAction)
            .disabled(chosen == nil)
        }
    }
}

/// Start a session, or watch the one that is running.
struct SessionCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Card {
            if let session = model.running, let tag = model.tags.first(where: { $0.id == session.tagID }) {
                running(session, tag)
            } else {
                SessionStarter()
            }
        }
    }

    private func running(_ session: FocusSession, _ tag: Tag) -> some View {
        let elapsed = session.duration(at: model.clock)
        let fraction = session.target.map { min(elapsed / max($0, 1), 1) }
        return VStack(spacing: 16) {
            HStack(spacing: 8) {
                Swatch(tag, size: 10, round: true)
                Text(String(format: L("%@ session"), tag.displayName)).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(String(format: L("since %@"), Fmt.time(session.start))).foregroundStyle(Theme.muted)
            }
            ZStack {
                Circle().stroke(Theme.bg, lineWidth: 12)
                Circle().trim(from: 0, to: fraction ?? 1)
                    .stroke(Palette.color(tag).opacity(fraction == nil ? 0.35 : 1),
                            style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    Text(Fmt.clock(session.target.map { $0 - elapsed } ?? elapsed))
                        .font(.system(size: 38, weight: .bold))
                        .monospacedDigit()
                    Text(session.target.map { String(format: L("left of %@"), Fmt.duration($0)) } ?? L("so far"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
            }
            .frame(width: 200, height: 200)
            .padding(.vertical, 4)
            Button { model.stopSession() } label: {
                Label(L("Stop"), systemImage: "stop.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(TRButtonStyle(kind: .prominent, height: 36))
        }
    }
}

/// The sessions of the day. Deleting one gives its records back their own
/// tags, and can be undone.
private struct SessionListCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var adds = false

    var body: some View {
        let sessions = model.daySessions
        Card(padding: EdgeInsets(top: 16, leading: 20, bottom: 12, trailing: 20)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    SectionTitle(title: model.isToday ? L("Today's sessions") : L("Sessions that day"))
                    Spacer()
                    Button { adds = true } label: {
                        Label(L("Add a past one"), systemImage: "plus").font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.trLink)
                    .help(L("Forgot to start a session? Mark the time afterwards."))
                    .popover(isPresented: $adds, arrowEdge: .bottom) {
                        PastSessionForm { adds = false }.environmentObject(model)
                    }
                }
                .padding(.bottom, 8)
                if sessions.isEmpty {
                    Hairline()
                    Text(L("No sessions. Records are tagged by the rules alone."))
                        .foregroundStyle(Theme.muted).padding(.vertical, 12)
                }
                ForEach(sessions.reversed()) { session in
                    Hairline()
                    row(session)
                }
            }
        }
    }

    private func row(_ session: FocusSession) -> some View {
        let tag = model.tags.first { $0.id == session.tagID }
        return HStack(spacing: 10) {
            Text("\(Fmt.time(session.start)) – \(session.end.map(Fmt.time) ?? L("now"))")
                .foregroundStyle(Theme.muted)
                .frame(width: 104, alignment: .leading)
            Swatch(tag)
            Text(tagName(tag)).fontWeight(.semibold)
            if let target = session.target {
                Badge(text: String(format: L("planned %@"), Fmt.duration(target)))
            }
            if !model.devices.isEmpty {
                Badge(text: model.deviceName(forDevice: session.device))
            }
            if session.isRunning {
                Text(L("running")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.live)
            }
            Spacer(minLength: 8)
            Text(Fmt.duration(session.duration(at: model.clock))).fontWeight(.semibold)
            if session.device.isEmpty {
                Button { model.deleteSession(session) } label: {
                    Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Delete this session"))
                .accessibilityLabel(L("Delete this session"))
            }
        }
        .padding(.vertical, 9)
    }
}

/// Marks a stretch of the day as a session after the fact.
private struct PastSessionForm: View {
    @EnvironmentObject private var model: AppModel
    var done: () -> Void
    @State private var tagID: Int64?
    @State private var from = Date()
    @State private var to = Date()

    var body: some View {
        let tags = model.tags.filter(\.enabled)
        let chosen = tags.first { $0.id == tagID } ?? tags.first
        let limit = min(model.dayInterval.end, model.latest)
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Add a past session")).font(.system(size: 14, weight: .semibold))
            TimeSpanFields(from: $from, to: $to, day: DateInterval(start: model.dayInterval.start, end: limit))
            FlowLayout(spacing: 6) {
                ForEach(tags) { tag in TagChoice(tag: tag, isOn: tag.id == chosen?.id) { tagID = tag.id } }
            }
            HStack {
                Spacer()
                Button(L("Cancel"), action: done).buttonStyle(.trBordered)
                Button(L("Add")) {
                    if let chosen { model.addPastSession(DateInterval(start: from, end: to), as: chosen) }
                    done()
                }
                .buttonStyle(.trProminent)
                .disabled(chosen == nil || from >= to)
            }
        }
        .padding(18)
        .frame(width: 400)
        .font(.system(size: 13))
        .onAppear {
            to = limit
            from = max(model.dayInterval.start, limit.addingTimeInterval(-3600))
        }
    }
}
