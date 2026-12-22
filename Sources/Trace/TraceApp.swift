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
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    /// The menus are there whether or not a window is, so this is where the
    /// app learns how to open its windows.
    private func teach() {
        AppDelegate.openMain = { openWindow(id: "main") }
        AppDelegate.openSettings = { openSettings() }
    }

    /// While text is being typed, undo is about the text.
    private var textUndo: UndoManager? {
        guard let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.isEditable else { return nil }
        guard let manager = text.undoManager, manager.canUndo || manager.canRedo else { return nil }
        return manager
    }

    private func undo() {
        if let textUndo { if textUndo.canUndo { textUndo.undo() } } else { model.undo() }
    }

    private func redo() {
        if let textUndo { if textUndo.canRedo { textUndo.redo() } } else { model.redo() }
    }

    /// Commands about a page need the window that shows it.
    private func show(_ pane: Pane) {
        AppDelegate.shared?.showMain()
        model.pane = pane
    }

    var body: some Commands {
        let _ = teach()
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoStack.last.map { String(format: L("Undo %@"), $0.name) } ?? L("Undo")) { undo() }
                .keyboardShortcut("z")
            Button(model.redoStack.last.map { String(format: L("Redo %@"), $0.name) } ?? L("Redo")) { redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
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
        CommandMenu(L("Records")) {
            ForEach(DayMode.allCases) { mode in
                Button(mode.title) { show(.day); model.dayMode = mode }
            }
            Divider()
            Button(L("Log time away…")) {
                AppDelegate.shared?.showMain()
                model.openLog()
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            Button(L("New rule…")) {
                AppDelegate.shared?.showMain()
                model.ruleDraft = RuleDraft()
            }
            Divider()
            let picked = model.selectedEvents
            Menu(L("Change tag")) {
                ForEach(model.tags.filter(\.enabled)) { tag in
                    Button(tag.displayName) {
                        if picked.isEmpty, let stretch = model.selection { model.retag(stretch, as: tag) } else { model.retag(picked, as: tag) }
                    }
                }
            }
            .disabled(picked.isEmpty && model.selection == nil)
            Button(L("Merge into one")) { model.merge(picked) }.disabled(!model.canMerge(picked))
            Button(L("Delete selected records")) { model.delete(picked) }.disabled(picked.isEmpty)
            Divider()
            Button(L("Back up…")) { model.saveBackup() }
            Button(L("Restore…")) { model.restoreBackup() }.disabled(model.isDemo)
        }
        CommandMenu(L("Sessions")) {
            Menu(L("Start Session")) {
                ForEach(model.tags.filter(\.enabled)) { tag in
                    Button(tag.displayName) { model.startSession(tag, minutes: nil) }
                }
            }
            Button(L("Stop Session")) { model.stopSession() }
                .disabled(model.running == nil)
            Divider()
            Button(watcher.isPaused ? L("Resume Recording") : L("Pause Recording")) { watcher.isPaused.toggle() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
        }
    }
}
