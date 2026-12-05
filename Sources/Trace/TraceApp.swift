import SwiftUI

@main
struct TraceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Trace", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.watcher)
                .frame(minWidth: WindowMetrics.pageMinWidth + (model.sidebarHidden ? 0 : WindowMetrics.sidebarWidth + 1),
                       minHeight: 600)
                // Rebuild the whole tree when the language changes so every
                // string is looked up again.
                .id(model.language)
                .task { Screenshots.runIfRequested(model: model) }
        }
        .defaultSize(width: 1360, height: 900)
        .windowStyle(.hiddenTitleBar)
        .commands {
            TraceCommands(model: model, watcher: model.watcher)
            CommandGroup(replacing: .help) {
                Button(L("Show the guide")) {
                    AppDelegate.shared?.showMain()
                    model.showsTour = true
                }
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
                .environmentObject(model.watcher)
                .id(model.language)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(model.watcher)
                .id(model.language)
        }
    }
}

/// The app's own menus. Everything a page offers with a button is here too,
/// so that it can be found and done from the keyboard.
private struct TraceCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var watcher: ActivityWatcher

    /// Commands about a page need the window that shows it.
    private func show(_ pane: Pane) {
        AppDelegate.shared?.showMain()
        model.pane = pane
    }

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button(L("Find")) {
                AppDelegate.shared?.showMain()
                model.find()
            }
            .keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            ForEach(Array(Pane.allCases.enumerated()), id: \.element) { index, pane in
                Button(pane.title) { show(pane) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            // On the Calendar page the same keys move by what it shows:
            // a day, a week, a month or a year, also ahead of today.
            let inCalendar = model.pane == .calendar
            Button(inCalendar ? L("Earlier") : L("Previous Day")) {
                if inCalendar { model.shiftCalendar(-1) } else { model.shiftDay(-1) }
            }
            .keyboardShortcut("[")
            .disabled(!inCalendar && !model.showsDay)
            Button(inCalendar ? L("Later") : L("Next Day")) {
                if inCalendar { model.shiftCalendar(1) } else { model.shiftDay(1) }
            }
            .keyboardShortcut("]")
            .disabled(inCalendar ? false : (!model.showsDay || model.isToday))
            Button(L("Go to Today")) {
                if inCalendar { model.calendarGoToToday() } else { model.goToToday() }
            }
            .keyboardShortcut("t")
            .disabled(inCalendar ? model.calendarShowsNow : (!model.showsDay || model.isToday))
            Divider()
            Button(model.sidebarHidden ? L("Show Sidebar") : L("Hide Sidebar")) { model.sidebarHidden.toggle() }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Divider()
        }
        CommandMenu(L("Sessions")) {
            Menu(L("Start Session")) {
                ForEach(model.tags.filter(\.enabled)) { tag in
                    Button(tag.displayName) { model.startSession(tag, minutes: nil) }
                }
            }
            .disabled(model.isDemo)
            Button(L("Stop Session")) { model.stopSession() }
                .disabled(model.running == nil)
            Divider()
            Button(watcher.isPaused ? L("Resume Recording") : L("Pause Recording")) { watcher.isPaused.toggle() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
        }
    }
}

/// The menu bar icon. It is always there, so it is also where the app
/// learns how to open its main window when the Dock icon is clicked.
private struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: "waveform.path.ecg")
            .onAppear { AppDelegate.shared?.openMain = { openWindow(id: "main") } }
            .task {
                // The delegate may finish launching after this view appears.
                try? await Task.sleep(for: .seconds(0.5))
                AppDelegate.shared?.openMain = { openWindow(id: "main") }
            }
    }
}
