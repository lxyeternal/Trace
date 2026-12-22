import SwiftUI
import TraceCore

/// The day as parallel lanes: one per tag or app for what was in front,
/// then sound, calls, and one per Mac. Bars that line up happened at the
/// same time.
struct GanttCard: View {
    @EnvironmentObject private var model: AppModel
    private var grouping: GanttGrouping { model.grouping == .app ? .app : .tag }
    @State private var showsAllOpen = false
    private let openLimit = 6

    private let labelWidth: CGFloat = 210
    private let rowHeight: CGFloat = 30

    var body: some View {
        let gantt = model.gantt(grouping)
        let schedule = model.schedule
        let scale = DayScale(day: model.day, first: firstMoment(gantt), last: lastMoment(gantt))
        Card(padding: EdgeInsets(top: 16, leading: 20, bottom: 18, trailing: 20)) {
            VStack(alignment: .leading, spacing: 10) {
                axis(scale)
                if !schedule.isEmpty {
                    section(L("CALENDAR"), rows: schedule.rows, scale: scale)
                    if !schedule.allDay.isEmpty {
                        Text(String(format: L("All day: %@"), schedule.allDay.map(\.title).joined(separator: ", ")))
                            .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                            .padding(.leading, schedule.rows.isEmpty ? 0 : labelWidth)
                    }
                }
                if let sessions = sessionRow {
                    section(L("STARTED BY HAND"), rows: [sessions], scale: scale)
                }
                section(L("IN FRONT"), rows: gantt.rows, scale: scale)
                if !gantt.background.isEmpty {
                    section(L("IN THE BACKGROUND"), rows: gantt.background, scale: scale)
                }
                if !gantt.open.isEmpty {
                    section(L("OPEN ALONGSIDE"), rows: showsAllOpen ? gantt.open : Array(gantt.open.prefix(openLimit)), scale: scale)
                    HStack(spacing: 12) {
                        Text(L("Solid: a window was on screen. Faint: open but out of sight. Not added to tracked time."))
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        if gantt.open.count > openLimit {
                            Button(showsAllOpen ? L("Show fewer") : String(format: L("Show all %d apps"), gantt.open.count)) {
                                showsAllOpen.toggle()
                            }
                            .buttonStyle(.trLink)
                        }
                    }
                    .font(.system(size: 12))
                    .padding(.top, 2)
                }
                if !gantt.devices.isEmpty {
                    section(L("MACS"), rows: gantt.devices, scale: scale)
                }
                if gantt.background.isEmpty && model.captureBackground {
                    Text(L("No sound or calls were recorded on this day."))
                        .font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 2)
                }
            }
        }
    }

    /// The sessions of the day as one lane.
    private var sessionRow: GanttRow? {
        let day = model.dayInterval
        let bars = model.daySessions.compactMap { session -> GanttBar? in
            let start = max(session.start, day.start), end = min(session.end ?? model.clock, day.end)
            guard end > start, let tag = model.tags.first(where: { $0.id == session.tagID }) else { return nil }
            return GanttBar(start: start, end: end, tag: tag, label: tag.displayName)
        }
        guard !bars.isEmpty else { return nil }
        return GanttRow(id: "sessions", kind: .session, label: "", tag: nil, bundleID: nil,
                        seconds: bars.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }, bars: bars)
    }

    private func firstMoment(_ gantt: Gantt) -> Date? {
        ([model.summary.first] + (gantt.background + gantt.open + model.schedule.rows).flatMap(\.bars).map { Optional($0.start) }).compactMap { $0 }.min()
    }

    private func lastMoment(_ gantt: Gantt) -> Date? {
        ([model.summary.last] + (gantt.background + gantt.open + model.schedule.rows).flatMap(\.bars).map { Optional($0.end) }).compactMap { $0 }.max()
    }

    private func axis(_ scale: DayScale) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: labelWidth, height: 1)
            GeometryReader { geo in
                let hours = Array(scale.hours)
                let step = geo.size.width / CGFloat(max(hours.count - 1, 1)) < 34 ? 2 : 1
                ForEach(hours.filter { ($0 - scale.hours.lowerBound) % step == 0 }, id: \.self) { hour in
                    Text(String(format: "%02d", hour))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .fixedSize()
                        .position(x: geo.size.width * CGFloat(hour - scale.hours.lowerBound) / CGFloat(max(hours.count - 1, 1)), y: 7)
                }
            }
            .frame(height: 14)
        }
        .padding(.top, 4)
        .accessibilityHidden(true)
    }

    private func section(_ title: String, rows: [GanttRow], scale: DayScale) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(Theme.muted)
                .padding(.top, 6)
                .padding(.bottom, 2)
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    label(row).frame(width: labelWidth, alignment: .leading)
                    GanttLane(row: row, scale: scale, showsNow: model.isToday, present: model.latest, selection: model.selection) { bar in
                        let interval = DateInterval(start: bar.start, end: bar.end)
                        model.selection = model.selection == interval ? nil : interval
                    }
                }
                .frame(height: rowHeight)
            }
        }
    }

    private func label(_ row: GanttRow) -> some View {
        HStack(spacing: 8) {
            switch row.kind {
            case .tag: Swatch(row.tag, size: 10).frame(width: 18)
            case .app, .open: AppIcon(bundleID: row.bundleID ?? "", size: 18)
            case .audio: symbol("speaker.wave.2.fill")
            case .mic: symbol("phone.fill")
            case .device: symbol("laptopcomputer")
            case .session: symbol("timer")
            case .calendar:
                Image(systemName: "calendar").font(.system(size: 11))
                    .foregroundStyle(row.tint.map(Color.init(rgb:)) ?? Theme.muted).frame(width: 18)
            }
            Text(name(row)).fontWeight(.medium).lineLimit(1)
            Spacer(minLength: 4)
            Text(Fmt.duration(row.seconds)).foregroundStyle(Theme.muted).padding(.trailing, 12)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 11)).foregroundStyle(Theme.muted).frame(width: 18)
    }

    private func name(_ row: GanttRow) -> String {
        switch row.kind {
        case .tag: return tagName(row.tag)
        case .audio: return L("Sound")
        case .mic: return L("Calls")
        case .session: return L("Sessions")
        default: return row.label
        }
    }
}

/// One lane: hour lines, the bars, and a line for the present moment.
private struct GanttLane: View {
    let row: GanttRow
    let scale: DayScale
    let showsNow: Bool
    var present = Date()
    let selection: DateInterval?
    let select: (GanttBar) -> Void
    @State private var hovered: GanttBar?

    private var barHeight: CGFloat { row.kind == .tag || row.kind == .app ? 18 : (row.kind == .open ? 12 : 14) }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    let count = max(scale.hours.count - 1, 1)
                    for index in 0...count {
                        let x = (size.width * CGFloat(index) / CGFloat(count)).rounded() + 0.5
                        var line = Path()
                        line.move(to: CGPoint(x: min(x, size.width - 0.5), y: 0))
                        line.addLine(to: CGPoint(x: min(x, size.width - 0.5), y: size.height))
                        context.stroke(line, with: .color(Theme.line.opacity(index % 2 == 0 ? 0.9 : 0.45)), lineWidth: 1)
                    }
                }
                if let selection {
                    Rectangle().fill(Theme.soft)
                        .frame(width: width * CGFloat(scale.length(selection.duration)))
                        .offset(x: width * CGFloat(scale.fraction(selection.start)))
                }
                bars(width: width, height: geo.size.height)
                if showsNow {
                    let now = scale.fraction(present)
                    if now >= 0, now <= 1 {
                        Rectangle().fill(Theme.live).frame(width: 1.5).offset(x: width * CGFloat(now))
                    }
                }
            }
            .frame(width: width, height: geo.size.height, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.kind == .calendar
            ? "\(row.label) \(Fmt.duration(row.seconds)): " + row.bars.map { "\($0.label) \(Fmt.time($0.start))" }.joined(separator: ", ")
            : "\(row.label) \(Fmt.duration(row.seconds))")
    }

    /// The bars in one drawing; a busy day has hundreds.
    private func bars(width: CGFloat, height: CGFloat) -> some View {
        Canvas { context, size in
            for (index, bar) in row.bars.enumerated() {
                let x = width * CGFloat(scale.fraction(bar.start)), w = self.width(of: bar, in: width)
                let rect = CGRect(x: x, y: (size.height - barHeight) / 2, width: w, height: barHeight)
                context.fill(Path(roundedRect: rect, cornerRadius: 4, style: .continuous), with: .color(color(bar)))
                // Planned, not measured: an outline sets it apart.
                if row.kind == .calendar || isLabelled {
                    context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3.5, style: .continuous),
                                   with: .color(row.kind == .calendar ? tint.opacity(0.8) : Palette.color(bar.tag)), lineWidth: 1)
                }
                guard !bar.label.isEmpty, row.kind != .tag else { continue }
                // An event's title may run on past its bar, up to the next one.
                let next = index + 1 < row.bars.count ? width * CGFloat(scale.fraction(row.bars[index + 1].start)) : width
                let room = row.kind == .calendar ? max(w, min(next - 4, width) - x) : w
                guard room > 54 else { continue }
                let label = context.resolve(Text(bar.label).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink))
                let line = label.measure(in: CGSize(width: 1000, height: barHeight))
                var clipped = context
                clipped.clip(to: Path(CGRect(x: x + 5, y: rect.minY, width: room - 10, height: barHeight)))
                clipped.draw(label, in: CGRect(x: x + 5, y: rect.midY - line.height / 2, width: max(line.width + 1, room - 10), height: line.height))
            }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            var found: GanttBar?
            if case .active(let point) = phase { found = bar(at: point.x, width: width) }
            if found?.id != hovered?.id { hovered = found }
        }
        .gesture(SpatialTapGesture().onEnded { tap in if let bar = bar(at: tap.location.x, width: width) { select(bar) } })
        .help(hovered.map(tip) ?? "")
    }

    private func width(of bar: GanttBar, in width: CGFloat) -> CGFloat {
        max(3, width * CGFloat(scale.length(bar.end.timeIntervalSince(bar.start))) - 1)
    }

    private func bar(at x: CGFloat, width: CGFloat) -> GanttBar? {
        row.bars.last { bar in
            let start = width * CGFloat(scale.fraction(bar.start))
            return x >= start && x <= start + self.width(of: bar, in: width)
        }
    }

    private var tint: Color { row.tint.map(Color.init(rgb:)) ?? Theme.muted }

    /// Bars with a name on them are pale, so that the name can be read on
    /// any of the tag colours.
    private var isLabelled: Bool { row.kind == .app || row.kind == .session }

    private func color(_ bar: GanttBar) -> Color {
        switch row.kind {
        case .calendar: return tint.opacity(0.22)
        case .device: return Theme.muted.opacity(0.5)
        case .audio, .mic: return Palette.color(bar.tag).opacity(0.38)
        case .open: return Palette.color(bar.tag).opacity(bar.faint ? 0.2 : 0.6)
        case .app, .session: return Palette.color(bar.tag).opacity(0.3)
        default: return Palette.color(bar.tag)
        }
    }

    private func tip(_ bar: GanttBar) -> String {
        let time = "\(Fmt.time(bar.start)) – \(Fmt.time(bar.end)) · \(Fmt.duration(bar.end.timeIntervalSince(bar.start)))"
        var what = bar.label.isEmpty ? (row.kind == .tag ? tagName(row.tag) : row.label) : bar.label
        if row.kind == .open { what += " · " + (bar.faint ? L("open, out of sight") : L("window on screen")) }
        return what.isEmpty ? time : "\(what) · \(time)"
    }
}
