import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A key combination that works in every app.
struct KeyCombo: Codable, Equatable {
    var code: UInt32
    /// Carbon modifier flags, as the system wants them.
    var modifiers: UInt32
    /// How it is written, e.g. "⌃⌥T".
    var label: String

    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // With Shift alone, or nothing, typing would set it off.
        guard !flags.intersection([.command, .option, .control]).isEmpty,
              let key = Self.name(event) else { return nil }
        var carbon = 0, text = ""
        if flags.contains(.control) { carbon |= controlKey; text += "⌃" }
        if flags.contains(.option) { carbon |= optionKey; text += "⌥" }
        if flags.contains(.shift) { carbon |= shiftKey; text += "⇧" }
        if flags.contains(.command) { carbon |= cmdKey; text += "⌘" }
        code = UInt32(event.keyCode)
        modifiers = UInt32(carbon)
        label = text + key
    }

    private static func name(_ event: NSEvent) -> String? {
        switch Int(event.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Escape, kVK_Delete, kVK_Tab: return nil
        default:
            let text = event.charactersIgnoringModifiers?.uppercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.count == 1 ? text : nil
        }
    }
}

/// What a key combination can do from anywhere.
enum GlobalAction: String, CaseIterable, Identifiable {
    case open, session
    var id: String { rawValue }
    fileprivate var number: UInt32 { self == .open ? 1 : 2 }
}

/// Registers the combinations the user chose. None is set to begin with, so
/// no other app loses a shortcut without being asked.
@MainActor
final class GlobalKeys: ObservableObject {
    static let shared = GlobalKeys()

    @Published private(set) var combos: [GlobalAction: KeyCombo] = [:]
    var perform: (GlobalAction) -> Void = { _ in }
    private var registered: [GlobalAction: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    /// Puts the saved combinations to work.
    func start() {
        guard handler == nil else { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let number = id.id
            DispatchQueue.main.async {
                guard let action = GlobalAction.allCases.first(where: { $0.number == number }) else { return }
                GlobalKeys.shared.perform(action)
            }
            return noErr
        }, 1, &kind, nil, &handler)
        for action in GlobalAction.allCases {
            guard let data = UserDefaults.standard.data(forKey: "key." + action.rawValue),
                  let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) else { continue }
            register(combo, for: action)
        }
    }

    /// Returns false when the system or another app holds on to the combination.
    @discardableResult
    func set(_ combo: KeyCombo?, for action: GlobalAction) -> Bool {
        let before = combos[action]
        unregister(action)
        guard let combo else {
            UserDefaults.standard.removeObject(forKey: "key." + action.rawValue)
            return true
        }
        guard !combos.values.contains(where: { $0.code == combo.code && $0.modifiers == combo.modifiers }),
              register(combo, for: action) else {
            if let before { register(before, for: action) }
            return false
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(combo), forKey: "key." + action.rawValue)
        return true
    }

    @discardableResult
    private func register(_ combo: KeyCombo, for action: GlobalAction) -> Bool {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x54524143), id: action.number)
        guard RegisterEventHotKey(combo.code, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return false }
        registered[action] = ref
        combos[action] = combo
        return true
    }

    private func unregister(_ action: GlobalAction) {
        if let ref = registered.removeValue(forKey: action) { UnregisterEventHotKey(ref) }
        combos[action] = nil
    }
}

/// Click, then press the keys.
struct KeyRecorder: View {
    @ObservedObject private var keys = GlobalKeys.shared
    let action: GlobalAction
    @State private var monitor: Any?
    @State private var failed = false

    var body: some View {
        HStack(spacing: 6) {
            if failed { Text(L("Already taken")).font(TypeScale.caption).foregroundStyle(Theme.warning) }
            Button { monitor == nil ? listen() : stop() } label: {
                Text(monitor != nil ? L("Press the keys…") : (keys.combos[action]?.label ?? L("Record shortcut"))).frame(minWidth: 90)
            }
            .buttonStyle(.trBordered)
            if keys.combos[action] != nil, monitor == nil {
                IconButton(symbol: "xmark", label: L("Remove shortcut")) { keys.set(nil, for: action); failed = false }
            }
        }
        .onDisappear(perform: stop)
    }

    private func listen() {
        failed = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if let combo = KeyCombo(event) {
                failed = !keys.set(combo, for: action)
                stop()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
