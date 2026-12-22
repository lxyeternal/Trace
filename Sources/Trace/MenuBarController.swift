import AppKit
import Combine
import SwiftUI

/// The icon in the menu bar and the panel under it. The panel is a window of
/// our own, so that it looks and behaves like the ones macOS puts there: close
/// under the bar, small corners, gone with a click anywhere else.
@MainActor
final class MenuBarController: NSObject {
    static let radius: CGFloat = 10

    private let model: AppModel
    private var watching: AnyCancellable?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var panel: Panel?
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    var isOpen: Bool { panel != nil }

    init(model: AppModel) {
        self.model = model
        super.init()
        item.button?.image = Self.icon
        // Dimmed while nothing is recorded, so that a pause is not forgotten.
        watching = model.watcher.$isPaused.sink { [weak self] paused in
            self?.item.button?.appearsDisabled = paused
            self?.item.button?.setAccessibilityValue(paused ? L("Paused") : L("Recording"))
        }
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }

    /// The line of the app icon, in the colour of the menu bar.
    static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(PulseShape().path(in: rect.insetBy(dx: -0.75, dy: -0.75)).cgPath)
            context.setLineWidth(1.7)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Trace"
        return image
    }()

    @objc func toggle() { isOpen ? close() : open() }

    func open() {
        guard panel == nil, let button = item.button, let bar = button.window else { return }
        // Made when it opens and let go when it closes, so that nothing is
        // drawn for a panel nobody sees.
        let host = NSHostingView(rootView: MenuBarView(close: { [weak self] in self?.close() })
            .environmentObject(model).environmentObject(model.watcher))
        let size = host.fittingSize
        // From here on the panel follows its contents by itself.
        host.sizingOptions = []
        let panel = Panel(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.setAccessibilityLabel("Trace")
        panel.contentView = Self.surface(host, size: size)
        panel.cancelled = { [weak self] in self?.close() }

        var origin = NSPoint(x: bar.frame.minX, y: bar.frame.minY - size.height - 4)
        if let screen = bar.screen ?? NSScreen.main {
            origin.x = min(max(origin.x, screen.visibleFrame.minX + 6), screen.visibleFrame.maxX - size.width - 6)
        }
        panel.setFrameOrigin(origin)
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        // The button takes its highlight back when the click ends.
        DispatchQueue.main.async { [weak self] in if self?.isOpen == true { button.highlight(true) } }
        watchForClicksElsewhere()
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        item.button?.highlight(false)
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach { $0.removeObserver($1) }
        observers = []
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return Self.dispose(panel) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { Self.dispose(panel) }
        }
    }

    private static func dispose(_ panel: Panel) {
        panel.orderOut(nil)
        panel.contentView = nil
    }

    /// The menu material, cut to small corners.
    private static func surface(_ content: NSView, size: NSSize) -> NSView {
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .menu
        effect.blendingMode = .behindWindow
        effect.state = .active
        // A mask, not a layer's corners: the window's shadow follows it.
        let side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        effect.maskImage = mask
        content.frame = effect.bounds
        content.autoresizingMask = [.width, .height]
        effect.addSubview(content)
        return effect
    }

    private func watchForClicksElsewhere() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated { if event.window !== self?.panel { self?.clickedElsewhere() } }
            return event
        }) { monitors.append(monitor) }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }))
        }
    }

    /// A click on the icon itself is left to `toggle`.
    private func clickedElsewhere() {
        if let bar = item.button?.window, bar.frame.contains(NSEvent.mouseLocation) { return }
        close()
    }

    /// Takes the keyboard without bringing the app to the front.
    private final class Panel: NSPanel {
        var cancelled: () -> Void = {}
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { cancelled() }
    }
}
