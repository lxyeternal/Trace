import SwiftUI
import TraceCore

/// The panel behind the menu bar icon: today's total at a glance.
struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var watcher: ActivityWatcher
    /// Puts the panel away.
    var close: () -> Void = {}
    @State private var height: CGFloat = 0
    @State private var todaySummary = DaySummary()
    @State private var todayBlocks: [Block] = []
    @State private var todayEvents: [ActivityEvent] = []

    private var state: (title: String, color: Color) {
        if watcher.isPaused { return (L("Paused"), Palette.color(3)) }
        if watcher.isIdle { return (L("Away"), Theme.muted) }
        return (L("Recording"), Theme.live)
    }

    /// What else is going on besides the app in front: calls, sound, windows
    /// on screen and apps open out of sight.
    private var alongside: [(symbol: String, color: Color, title: String, apps: String)] {
        func names(_ list: [String], limit: Int = 6) -> String {
            let sorted = Array(Set(list)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            let shown = sorted.prefix(limit).joined(separator: L(", "))
            return sorted.count > limit ? String(format: L("%@ and %d more"), shown, sorted.count - limit) : shown
        }
        let front = watcher.current?.bundleID
        var lines: [(symbol: String, color: Color, title: String, apps: String)] = []
        let calls = watcher.background.filter { $0.layer == .mic }.map(\.appName)
        let sound = watcher.background.filter { $0.layer == .audio }.map(\.appName)
        let showing = watcher.open.filter { $0.isShowing && $0.bundleID != front }.map(\.appName)
        let hidden = watcher.open.filter { !$0.isShowing && $0.bundleID != front }.map(\.appName)
        if !calls.isEmpty { lines.append(("phone.fill", Theme.muted, L("On a call"), names(calls))) }
        if !sound.isEmpty { lines.append(("speaker.wave.2.fill", Theme.muted, L("Playing sound"), names(sound))) }
        if !showing.isEmpty { lines.append(("macwindow", Theme.muted, L("On screen"), names(showing))) }
        if !hidden.isEmpty { lines.append(("square.stack.3d.down.right", Theme.muted, L("Out of sight"), names(hidden))) }
        return lines
    }

    var body: some View {
        let summary = model.isToday ? model.summary : todaySummary
        let blocks = model.isToday ? model.blocks : todayBlocks
        let counting = model.countingNow(in: model.isToday ? model.events : todayEvents)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(L("Tracked today")).fontWeight(.semibold)
                        Spacer()
                        Circle().fill(state.color).frame(width: 7, height: 7)
                        Text(state.title).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Text(Fmt.duration(summary.total)).font(TypeScale.display(30)).tracking(-0.5)
                }
                if summary.total > 0 {
                    DayRibbon(scale: DayScale(day: Calendar.current.startOfDay(for: Date()), first: summary.first, last: summary.last),
                              blocks: blocks, now: model.latest, height: 16, onSelect: { block in
                        if !model.isToday { model.goToToday() }
                        model.openDay(during: DateInterval(start: block.start, end: block.end))
                        openTrace()
                    })
                        .padding(.top, 4)
                    VStack(spacing: 0) {
                        ForEach(summary.byTag.prefix(3)) { total in
                            Button {
                                if !model.isToday { model.goToToday() }
                                model.openDay()
                                model.tagFilter = total.id
                                openTrace()
                            } label: {
                                HStack(spacing: 8) {
                                    Swatch(total.tag, size: 8, round: true)
                                    Text(tagName(total.tag)).lineLimit(1)
                                    Spacer()
                                    Text(Fmt.duration(total.seconds)).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(MenuRowStyle())
                            .help(L("Show this tag in Trace"))
                        }
                    }
                    .padding(.horizontal, -Self.inset)
                }
            }
            .padding(.horizontal, Self.inset)
            .padding(.top, 11)
            .padding(.bottom, summary.total > 0 ? 5 : 10)

            if let away = model.awayQuestion {
                separator
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("What did you do?")).fontWeight(.medium)
                        Text("\(Fmt.time(away.start)) – \(Fmt.time(away.end)) · \(Fmt.duration(away.duration))")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button(L("Write it down")) {
                        if !model.isToday { model.goToToday() }
                        model.openLog()
                        openTrace()
                    }
                    .controlSize(.small)
                    Button { model.awayQuestion = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L("Dismiss"))
                }
                .padding(.horizontal, Self.inset).padding(.vertical, 8)
            }
            separator
            sectionTitle(L("Current activity"))
            VStack(alignment: .leading, spacing: 1) {
                if let current = watcher.current {
                    HStack(spacing: 8) {
                        AppIcon(bundleID: current.bundleID, size: 18)
                        Text(current.headline).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        if let since = watcher.currentSince {
                            Text(Fmt.duration(max(60, Date().timeIntervalSince(since)))).foregroundStyle(.secondary)
                        }
                    }
                    if let counting {
                        HStack(spacing: 8) {
                            Swatch(counting.tag, size: 8, round: true).frame(width: 18)
                            CountingRow(counting: counting, summary: summary)
                        }
                        .frame(minHeight: 20)
                    }
                } else {
                    Text(watcher.isPaused ? L("Recording is paused")
                         : watcher.isIdle ? L("Away from the keyboard and mouse")
                         : watcher.isSelfInFront ? L("Trace itself is in front") : L("Nothing in front right now"))
                        .fontWeight(.medium)
                }
            }
            .padding(.horizontal, Self.inset)
            .padding(.bottom, 8)

            if !watcher.isPaused, !alongside.isEmpty {
                separator
                sectionTitle(L("Also open now"))
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(alongside, id: \.title) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: line.symbol).font(.system(size: 10)).foregroundStyle(line.color).frame(width: 18)
                            Text(line.title).foregroundStyle(.secondary).fixedSize()
                            Text(line.apps).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(size: 12))
                    }
                }
                .padding(.horizontal, Self.inset)
                .padding(.bottom, 8)
            }

            separator
            PanelTags(counting: counting).padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 9)

            separator
            VStack(spacing: 0) {
                Button {
                    if watcher.isPaused { watcher.isPaused = false } else { watcher.pause(for: 15 * 60) }
                } label: {
                    MenuRowLabel(title: watcher.isPaused ? L("Resume") : L("Pause 15 minutes"), symbol: watcher.isPaused ? "play" : "pause")
                }
                .buttonStyle(MenuRowStyle())
                Button(action: openTrace) {
                    MenuRowLabel(title: L("Open Trace"), symbol: "macwindow")
                }
                .buttonStyle(MenuRowStyle())
            }
            .padding(.vertical, 5)

            separator
            VStack(spacing: 0) {
                Button {
                    close()
                    AppDelegate.shared?.showSettings()
                } label: { MenuRowLabel(title: L("Settings…"), symbol: "gearshape") }
                    .buttonStyle(MenuRowStyle())
                Button { NSApp.terminate(nil) } label: { MenuRowLabel(title: L("Quit Trace"), symbol: "power") }
                    .buttonStyle(MenuRowStyle())
            }
            .padding(.vertical, 5)
        }
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geo in
            Color.clear.preference(key: PanelHeightKey.self, value: geo.size.height)
        })
        .onPreferenceChange(PanelHeightKey.self) { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(PanelSizer(height: height))
        // The fine line around a menu.
        .overlay {
            RoundedRectangle(cornerRadius: MenuBarController.radius).strokeBorder(.primary.opacity(0.14), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .font(.system(size: 13))
        .monospacedDigit()
        .task(id: model.day) {
            // Looking in the menu bar must leave the window's date and selection alone.
            if model.isToday {
                model.reload()
                return
            }
            while !Task.isCancelled, let day = Calendar.current.dateInterval(of: .day, for: Date()) {
                let events = model.events(in: day)
                todaySummary = Analyzer.summarize(events, in: day, tagger: model.tagger)
                todayEvents = events
                todayBlocks = Analyzer.blocks(events, in: day, tagger: model.tagger)
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func openTrace() {
        close()
        AppDelegate.shared?.showMain()
    }

    /// Where text starts, from either side.
    fileprivate static let inset: CGFloat = 14

    private var separator: some View {
        Rectangle().fill(.primary.opacity(0.1)).frame(height: 1).padding(.horizontal, Self.inset)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Self.inset)
            .padding(.top, 8)
            .padding(.bottom, 5)
    }
}

/// What the time counts as, one click each, as the round switches of Control
/// Center: "Automatic" leaves it to the rules.
private struct PanelTags: View {
    @EnvironmentObject private var model: AppModel
    let counting: Tagger.Counting?
    @State private var minutes = 0

    var body: some View {
        let running = model.running
        let counting = running == nil ? counting : nil
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L("Tags")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let running {
                    let spent = running.duration(at: model.clock)
                    Text(Fmt.clock(running.target.map { $0 - spent } ?? spent)).font(.system(size: 13, weight: .semibold))
                    Button { model.stopSession() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 10))
                            .frame(width: 22, height: 22).background(.primary.opacity(0.1), in: Circle()).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Stop Session"))
                    .accessibilityLabel(L("Stop Session"))
                } else {
                    // All in sight: a menu here would close each time the panel is drawn anew.
                    Picker(L("For how long"), selection: $minutes) {
                        Image(systemName: "infinity").accessibilityLabel(L("Until I stop")).help(L("Until I stop")).tag(0)
                        ForEach([25, 50, 60, 120], id: \.self) { Text(Fmt.duration(TimeInterval($0 * 60))).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .help(L("For how long"))
                }
            }
            .frame(height: 22)
            .padding(.horizontal, 4)
            choice(counting?.automatic.map { L("Automatic") + " · " + $0.displayName } ?? L("Automatic"), symbol: "wand.and.stars",
                   color: Theme.accent, isOn: running == nil) { if running != nil { model.stopSession() } }
                .help(L("Tags follow the rules"))
            EvenRows(spacing: 6, minColumns: 2) {
                ForEach(model.tags.filter(\.enabled)) { tag in
                    let isOn = running?.tagID == tag.id
                    choice(tag.displayName, symbol: nil, color: Palette.color(tag), isOn: isOn, counts: counting?.tag?.id == tag.id ? counting?.source : nil) {
                        if isOn { model.stopSession() } else { model.startSession(tag, minutes: minutes == 0 ? nil : minutes) }
                    }
                    .help(isOn ? L("Stop Session") : String(format: L("Start %@"), tag.displayName))
                }
            }
        }
    }

    private func choice(_ title: String, symbol: String?, color: Color, isOn: Bool, counts: Tagger.Counting.Source? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                ZStack {
                    Circle().fill(isOn ? color : color.opacity(0.2))
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(isOn ? .white : color)
                    } else if isOn {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    } else if counts == .rules {
                        Image(systemName: "wand.and.stars").font(.system(size: 10, weight: .semibold)).foregroundStyle(color)
                    } else {
                        Circle().fill(color).frame(width: 8, height: 8)
                    }
                }
                .frame(width: 20, height: 20)
                Text(title).fontWeight(isOn || counts != nil ? .semibold : .regular).lineLimit(1)
            }
        }
        .buttonStyle(ChoiceStyle(tint: isOn ? color : nil))
        .overlay {
            if counts != nil {
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(color, lineWidth: 1).allowsHitTesting(false)
            }
        }
        .accessibilityValue(counts == nil ? "" : L("Now"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ChoiceStyle: ButtonStyle {
    let tint: Color?

    func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration, tint: tint) }

    private struct Tile: View {
        let configuration: Configuration
        let tint: Color?
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            configuration.label
                .padding(.leading, 6).padding(.trailing, 9)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(tint.map { $0.opacity(0.2) } ?? .primary.opacity(0.05), in: shape)
                .background(.primary.opacity(configuration.isPressed ? 0.12 : (hovering ? 0.06 : 0)), in: shape)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// The contents of a row that looks and behaves like a menu item.
private struct MenuRowLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(title)
            Spacer(minLength: 12)
        }
    }
}

/// A full-width row that lights up under the pointer, like a menu item.
private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, MenuBarView.inset - 5)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .background(.primary.opacity(configuration.isPressed ? 0.16 : (hovering ? 0.09 : 0)),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
                .padding(.horizontal, 5)
                .onHover { hovering = $0 }
        }
    }
}

private struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Keeps the panel's window as tall as its contents. The window grows by
/// itself when the contents do, but does not shrink again: after the list of
/// tags folded away it stayed tall, with the contents adrift in the middle.
private struct PanelSizer: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let height = height
        DispatchQueue.main.async {
            guard height > 0, let window = view.window, abs(window.frame.height - height) > 0.5 else { return }
            // The top edge stays where it is, under the menu bar.
            var frame = window.frame
            frame.origin.y = frame.maxY - height
            frame.size.height = height
            window.setFrame(frame, display: true)
        }
    }
}
