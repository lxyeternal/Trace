import SwiftUI
import TraceCore

extension Pane {
    var title: String {
        switch self {
        case .day: return L("My Day")
        case .timeline: return L("Timeline")
        case .calendar: return L("Calendar")
        case .focus: return L("Focus")
        case .reports: return L("Reports")
        case .tags: return L("Tags")
        case .rules: return L("Rules")
        }
    }

    var icon: String {
        switch self {
        case .day: return "sun.max"
        case .timeline: return "clock"
        case .calendar: return "calendar"
        case .focus: return "scope"
        case .reports: return "chart.bar"
        case .tags: return "tag"
        case .rules: return "wand.and.stars"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var watcher: ActivityWatcher

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
        .ignoresSafeArea()
        .background(InitialFocus())
        .sheet(isPresented: $model.showsOnboarding) {
            OnboardingView()
                .environmentObject(model)
                .environmentObject(watcher)
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $model.showsTour) {
            TourView().environmentObject(model)
        }
    }

    private var content: some View {
        HStack(spacing: 0) {
            if !model.sidebarHidden {
                Sidebar()
                    .frame(width: WindowMetrics.sidebarWidth)
                    .background(MaterialBackground(material: .sidebar))
                    .overlay(alignment: .trailing) { Divider() }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            VStack(spacing: 0) {
                if !watcher.isTrusted && !model.showsOnboarding { PermissionBanner() }
                if let notice = model.sessionNotice {
                    SessionNoticeBanner(notice: notice)
                } else if let away = model.awayQuestion {
                    AwayBanner(away: away)
                }
                Group {
                    switch model.pane {
                    case .day: DayView()
                    case .timeline: TimelinePage()
                    case .calendar: CalendarView()
                    case .focus: FocusView()
                    case .reports: ReportsView()
                    case .tags: TagsView()
                    case .rules: RulesView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .id(model.pane)
                .transition(.opacity)
            }
            .background(Theme.bg)
            .overlay(alignment: .bottom) {
                if let toast = model.toast {
                    ToastView(toast: toast).id(toast.id).padding(.bottom, 20)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: model.toast?.id)
        }
        .background(Theme.bg)
        .sheet(item: $model.ruleDraft) { draft in
            RuleEditor(draft: draft).environmentObject(model)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.pane)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: model.sidebarHidden)
        .font(.system(size: 13))
        .foregroundStyle(Theme.ink)
        .monospacedDigit()
    }
}

/// Takes the keyboard when the window opens, so that it does not start out in
/// the search field.
private struct InitialFocus: NSViewRepresentable {
    final class Holder: NSView {
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { false }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
            window?.makeFirstResponder(self)
        }
    }

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ view: Holder, context: Context) {}
}

enum WindowMetrics {
    /// The window has no visible title bar, but its top strip (28 points)
    /// still moves the window when dragged. Pages keep their buttons below
    /// it: a click with the slightest movement would otherwise nudge the window.
    static let pageTopInset: CGFloat = 34
    static let sidebarWidth: CGFloat = 224
    /// The narrowest a page is allowed to get.
    static let pageMinWidth: CGFloat = 720
}

/// Keep navigation and search in reach even at the end of a long day.
struct Page<Header: View, Content: View>: View {
    /// Reset only the scrollable content when the user changes the results.
    /// Keeping the header mounted preserves the insertion point while typing.
    var scrollKey: AnyHashable = ""
    /// The content fills the window and scrolls by itself.
    var fills = false
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @EnvironmentObject private var model: AppModel

    var body: some View {
        GeometryReader { geo in
            let margin: CGFloat = geo.size.width < 860 ? 20 : 28
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, margin)
                    .padding(.top, WindowMetrics.pageTopInset)
                    .padding(.bottom, 16)
                if !model.devices.isEmpty, model.showsDay || model.pane == .reports {
                    DeviceTabs().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, margin).padding(.bottom, 14)
                }
                if fills {
                    VStack(alignment: .leading, spacing: 14) { content }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.horizontal, margin)
                        .padding(.bottom, 24)
                } else {
                    ScrollView {
                        // Lazy, so that a page opens before what is further down is made.
                        LazyVStack(alignment: .leading, spacing: 20) { content }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(.horizontal, margin)
                            .padding(.top, 4)
                            .padding(.bottom, 32)
                    }
                    .id(scrollKey)
                    .id(model.showsDay ? model.day : nil)
                }
            }
            .environment(\.pageWidth, geo.size.width - margin * 2)
        }
    }
}

/// The top of a page about one day: the way through the days, and the day.
struct DayHeader<Trailing: View>: View {
    @EnvironmentObject private var model: AppModel
    @State private var picking = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        PageHeader(title: "") {
            PeriodSteps(isCurrent: model.isToday, canGoForward: !model.isToday, backLabel: L("Previous day"),
                        forwardLabel: L("Next day"), back: { model.shiftDay(-1) }, today: { model.goToToday() },
                        forward: { model.shiftDay(1) })
            Button { picking = true } label: {
                HStack(spacing: 6) {
                    Text(Fmt.dayTitle(model.day)).font(TypeScale.title).tracking(-0.4).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 6)
                .frame(height: 30)
                .fixedSize()
            }
            .buttonStyle(RowFeedback())
            .help(L("Choose date"))
            .popover(isPresented: $picking, arrowEdge: .bottom) {
                DatePicker(L("Choose date"), selection: Binding(
                    get: { model.day },
                    set: { date in
                        model.day = Calendar.current.startOfDay(for: date)
                        picking = false
                    }), in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .environment(\.locale, L10n.locale)
                    .padding()
            }
        } trailing: {
            trailing
        }
    }
}

private struct PageWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1100
}

extension EnvironmentValues {
    /// Width a page has for its cards, so that rows of cards can fold when
    /// the window is narrow.
    var pageWidth: CGFloat {
        get { self[PageWidthKey.self] }
        set { self[PageWidthKey.self] = newValue }
    }
}

/// Cards side by side, or one above the other on a page narrower than `below`.
struct Fold<Content: View>: View {
    var below: CGFloat = 860
    var spacing: CGFloat = 20
    @ViewBuilder var content: Content
    @Environment(\.pageWidth) private var width

    var body: some View {
        if width < below {
            VStack(alignment: .leading, spacing: spacing) { content }
        } else {
            HStack(alignment: .top, spacing: spacing) { content }
        }
    }
}

/// The width of a card that sits beside another in a `Fold`: limited while
/// they are side by side, the full page once they are folded.
private struct ColumnWidth: ViewModifier {
    let min: CGFloat?
    let max: CGFloat?
    let below: CGFloat
    @Environment(\.pageWidth) private var width

    func body(content: Content) -> some View {
        if width < below {
            content.frame(maxWidth: .infinity)
        } else {
            content.frame(minWidth: min, maxWidth: max)
        }
    }
}

extension View {
    func column(min: CGFloat? = nil, max: CGFloat? = nil, below: CGFloat = 860) -> some View {
        modifier(ColumnWidth(min: min, max: max, below: below))
    }

    func column(width: CGFloat, below: CGFloat = 860) -> some View {
        modifier(ColumnWidth(min: width, max: width, below: below))
    }
}

private struct Sidebar: View {
    @EnvironmentObject private var model: AppModel

    private var deviceLabel: String {
        switch model.deviceFilter {
        case nil: return L("All Macs")
        case "": return model.deviceName
        case let id?: return model.deviceName(forDevice: id)
        }
    }

    /// A Mac's name followed by its time on the selected day.
    private func menuTitle(_ name: String, device: String) -> String {
        guard let seconds = model.deviceTotals[device], seconds >= 1 else { return name }
        return "\(name)  –  \(Fmt.duration(seconds))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                BrandMark(size: 30)
                Text("Trace").font(.system(size: 16, weight: .bold)).tracking(-0.2)
                Spacer(minLength: 0)
                SidebarToggle()
            }
            .padding(.leading, 8)

            VStack(spacing: 3) {
                ForEach(Pane.allCases) { pane in
                    if pane == .tags { Divider().padding(.horizontal, 10).padding(.vertical, 8) }
                    let isOn = model.pane == pane
                    Button { model.pane = pane } label: {
                        HStack(spacing: 11) {
                            Image(systemName: pane.icon)
                                .symbolVariant(isOn ? .fill : .none)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 20)
                            Text(pane.title)
                                .font(.system(size: 14, weight: isOn ? .semibold : .regular))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(isOn ? Theme.accent.opacity(0.15) : .clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(RowFeedback(radius: 10))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }

            if !model.devices.isEmpty {
                Menu {
                    Button(L("All Macs")) { model.deviceFilter = nil }
                    Divider()
                    Button(menuTitle(model.deviceName + " · " + L("this Mac"), device: "")) { model.deviceFilter = "" }
                    ForEach(model.devices) { device in
                        Button(menuTitle(device.displayName, device: device.id)) { model.deviceFilter = device.id }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "laptopcomputer").font(.system(size: 12, weight: .medium)).frame(width: 16)
                        Text(deviceLabel).fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line))
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .accessibilityLabel(L("Show records from"))
            }

            ScrollView {
                if !model.summary.byTag.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.isToday ? L("TODAY") : Fmt.day(model.day))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 5)
                        ForEach(model.summary.byTag) { total in
                            SidebarTagRow(total: total)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 8) {
                SettingsLink {
                    HStack(spacing: 10) {
                        Image(systemName: "gearshape").font(.system(size: 13, weight: .medium)).frame(width: 16)
                        Text(L("Settings")).fontWeight(.medium)
                        Spacer()
                    }
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowFeedback())
                if model.running != nil { RunningSessionPill() }
                RecordingStatus()
            }
        }
        .padding(EdgeInsets(top: 46, leading: 12, bottom: 16, trailing: 12))
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Folds the sidebar away or brings it back.
struct SidebarToggle: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button { model.sidebarHidden.toggle() } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.muted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(RowFeedback())
        .help(model.sidebarHidden ? L("Show Sidebar") : L("Hide Sidebar"))
        .accessibilityLabel(model.sidebarHidden ? L("Show Sidebar") : L("Hide Sidebar"))
    }
}

/// A tag and its time for the day; a click shows the day for that tag alone.
private struct SidebarTagRow: View {
    @EnvironmentObject private var model: AppModel
    let total: TagTotal
    @State private var hovering = false

    var body: some View {
        let isOn = (model.pane == .day || model.pane == .timeline) && model.tagFilter == total.id
        Button {
            if isOn { model.tagFilter = nil } else {
                // The Timeline page answers the same question; stay there.
                if model.pane != .timeline { model.openDay() }
                model.tagFilter = total.id
            }
        } label: {
            HStack(spacing: 10) {
                Swatch(total.tag, size: 9, round: true).frame(width: 16)
                Text(tagName(total.tag)).lineLimit(1).fontWeight(isOn ? .semibold : .regular)
                Spacer(minLength: 4)
                Text(Fmt.duration(total.seconds)).font(TypeScale.caption).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(isOn || hovering ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(isOn ? L("Show all tags again") : L("Show only this tag"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Bottom of the sidebar: whether Trace is recording, and what.
struct RecordingStatus: View {
    @EnvironmentObject private var watcher: ActivityWatcher

    private var state: (title: String, color: Color) {
        if watcher.isPaused { return (L("Paused"), Palette.color(3)) }
        if watcher.isIdle { return (L("Away"), Theme.muted) }
        return (L("Recording"), Theme.live)
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(state.color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(state.title).fontWeight(.semibold)
                if let current = watcher.current {
                    Text(current.headline)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !watcher.isPaused, !watcher.background.isEmpty {
                    // What is heard or on a call right now, in front or not.
                    HStack(spacing: 4) {
                        Image(systemName: watcher.background.contains { $0.layer == .mic } ? "phone.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 8))
                        Text(Set(watcher.background.map(\.appName)).sorted().joined(separator: L(", ")))
                            .lineLimit(1)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 4)
            IconButton(symbol: watcher.isPaused ? "play.fill" : "pause.fill",
                       label: watcher.isPaused ? L("Resume recording") : L("Pause recording")) {
                watcher.isPaused.toggle()
            }
        }
        .padding(10)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Explains why Accessibility access is needed and how to grant it.
struct PermissionBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield").font(.system(size: 20)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Accessibility permission needed")).fontWeight(.semibold)
                Text(L("Trace uses it to read window titles, file paths and page URLs. It never records keystrokes or screen contents."))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            Button(L("Open System Settings")) {
                AXReader.requestTrust()
                AXReader.openSettings()
            }
            .buttonStyle(.trProminent)
        }
        .padding(14)
        .background(Theme.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(EdgeInsets(top: WindowMetrics.pageTopInset, leading: 28, bottom: 0, trailing: 28))
    }
}

/// Says what happened to a session while the user was away, with a way back.
struct SessionNoticeBanner: View {
    @EnvironmentObject private var model: AppModel
    let notice: SessionNotice

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: notice.kind == .ended ? "moon.zzz" : "figure.walk")
                .font(.system(size: 18)).foregroundStyle(Theme.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title).fontWeight(.semibold)
                Text(notice.detail).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(2)
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            Button(notice.undoTitle) { model.undoSessionNotice() }.buttonStyle(.trBordered)
            IconButton(symbol: "xmark", label: L("Dismiss")) { model.sessionNotice = nil }
        }
        .padding(14)
        .background(Theme.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(EdgeInsets(top: WindowMetrics.pageTopInset, leading: 28, bottom: 0, trailing: 28))
        .transition(.opacity)
    }
}

/// The session that is running, with its clock and a stop button.
struct RunningSessionPill: View {
    @EnvironmentObject private var model: AppModel
    /// Without the tinted box, for the menu bar panel.
    var plain = false

    var body: some View {
        if let session = model.running, let tag = model.tags.first(where: { $0.id == session.tagID }) {
            let elapsed = session.duration(at: model.clock)
            HStack(spacing: 8) {
                Swatch(tag, size: 8, round: true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(tag.displayName).fontWeight(.semibold).lineLimit(1)
                    Text(session.target.map { String(format: L("%@ left"), Fmt.clock($0 - elapsed)) } ?? Fmt.clock(elapsed))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                Button(L("Stop")) { model.stopSession() }
                    .buttonStyle(TRButtonStyle(kind: .bordered, height: 24))
            }
            .padding(plain ? 0 : 10)
            .background(Palette.color(tag).opacity(plain ? 0 : 0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { model.pane = .focus }
            .help(L("Everything you do now counts towards this tag"))
        }
    }
}

/// Asks what the user did while they were gone. Can be answered, put off or
/// ignored; nothing else waits for it.
struct AwayBanner: View {
    @EnvironmentObject private var model: AppModel
    let away: DateInterval

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "figure.walk.circle").font(.system(size: 20)).foregroundStyle(Theme.accent).frame(width: 24)
            Text(String(format: L("What did you do from %1$@ to %2$@?"), Fmt.time(away.start), Fmt.time(away.end))).fontWeight(.semibold)
            .layoutPriority(1)
            Spacer(minLength: 12)
            // The usual answers take one click, and can be undone.
            ForEach(OfflineForm.ideas.prefix(3), id: \.self) { idea in
                Button(idea) { model.logOffline(away, title: idea, tag: nil) }.buttonStyle(.trBordered)
            }
            Button(L("Other…")) { model.openLog() }.buttonStyle(.trBordered)
            IconButton(symbol: "xmark", label: L("Dismiss")) { model.awayQuestion = nil }
        }
        .padding(14)
        .background(Theme.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(EdgeInsets(top: WindowMetrics.pageTopInset, leading: 28, bottom: 0, trailing: 28))
        .transition(.opacity)
    }
}

/// A note at the foot of the window that goes away by itself.
struct ToastView: View {
    @EnvironmentObject private var model: AppModel
    let toast: Toast

    var body: some View {
        HStack(spacing: 14) {
            Text(toast.text).lineLimit(2)
            if let action = toast.action {
                Button(action) {
                    model.toast = nil
                    toast.perform()
                }
                .buttonStyle(.plain)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 40)
        .background(Theme.panel, in: Capsule())
        .overlay(Capsule(style: .circular).strokeBorder(Theme.line))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
        .padding(.horizontal, 28)
        .onAppear { AccessibilityNotification.Announcement(toast.text).post() }
    }
}
