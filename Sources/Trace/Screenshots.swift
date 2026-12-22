import AppKit
import SwiftUI
import TraceCore

/// Takes the screenshots used in the README. Started with
/// `--demo --shots <folder>`: the app walks through its pages, saves one
/// PNG per page into the folder and quits. It draws its own window, so no
/// screen recording permission is involved.
@MainActor
enum Screenshots {
    private struct Shot {
        let name: String
        let prepare: (AppModel) -> Void
    }

    static func runIfRequested(model: AppModel) {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--shots"), index + 1 < args.count else { return }
        let folder = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let shots: [Shot] = [
            Shot(name: "day") { $0.openDay() },
            Shot(name: "stretch") { model in
                let start = model.day.addingTimeInterval(10 * 3600)
                model.openDay(during: DateInterval(start: start, duration: 5400))
            },
            Shot(name: "session") { model in
                model.openDay()
                if let tag = model.tag(named: "Study") { model.startSession(tag, minutes: 25) }
            },
            Shot(name: "undo") { model in
                if let session = model.running { model.deleteSession(session) }
                if let first = model.blocks.first, let tag = model.tag(named: "Design") {
                    model.retag(DateInterval(start: first.start, end: first.end), as: tag)
                }
            },
            Shot(name: "timeline") { model in
                model.undo()
                model.openDay()
                model.timelineLayout = .hours
                model.pane = .timeline
            },
            Shot(name: "timeline-list") { $0.timelineLayout = .list },
            Shot(name: "timeline-web") { $0.timelineKind = .web },
            Shot(name: "search") { model in
                model.timelineKind = .all
                model.query = "GRDB"
                model.searchesAllDays = true
            },
            Shot(name: "timeline-tag") { model in
                model.query = ""
                model.tagFilter = model.tag(named: "Development")?.id
            },
            Shot(name: "column") { $0.openDay(.timeline) },
            Shot(name: "day-tag") { model in
                model.openDay()
                model.tagFilter = model.tag(named: "Communication")?.id
            },
            Shot(name: "documents") { model in
                model.openDay()
                model.grouping = .document
            },
            Shot(name: "lanes") { $0.openDay(.lanes) },
            Shot(name: "projects") { model in
                model.openDay()
                model.grouping = .project
            },
            Shot(name: "records") { model in
                // Open the record of the documentation page.
                model.grouping = .tag
                if let id = model.events.first(where: { $0.title.hasPrefix("AXUIElement") })?.id { model.showRecord(id) }
            },
            Shot(name: "filtered") { model in
                if let app = model.summary.byApp.first { model.showRecords(filter: .app(app.bundleID, app.appName)) }
            },
            Shot(name: "several") { model in
                model.openDay(.records)
                model.selectedIDs = Set(model.events.suffix(4).compactMap(\.id))
            },
            Shot(name: "calendar") { model in
                model.pane = .calendar
                model.calendarGoToToday()
                model.calendarMode = .day
            },
            Shot(name: "calendar-week") { $0.calendarMode = .week },
            Shot(name: "calendar-month") { $0.calendarMode = .month },
            Shot(name: "calendar-year") { $0.calendarMode = .year },
            Shot(name: "focus") { $0.pane = .focus },
            Shot(name: "reports") { $0.showReport(.week) },
            Shot(name: "year") { $0.showReport(.year) },
            Shot(name: "tags") { $0.showTagPage(nil) },
            Shot(name: "tag-projects") { $0.tagSection = .projects },
            Shot(name: "rules") { $0.pane = .rules },
            Shot(name: "untagged") { $0.showUntagged() },
            Shot(name: "day-dark") { model in
                model.openDay()
                NSApp.appearance = NSAppearance(named: .darkAqua)
            },
            Shot(name: "day-zh") { model in
                NSApp.appearance = NSAppearance(named: .aqua)
                model.language = .zhHans
            },
        ]

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else {
                NSApp.terminate(nil)
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            // `--shot-size 941x700` checks a layout at another window size;
            // `--no-sidebar` does so with the sidebar folded away.
            var size = NSSize(width: 1320, height: 860)
            if let at = args.firstIndex(of: "--shot-size"), at + 1 < args.count {
                let parts = args[at + 1].split(separator: "x").compactMap { Double($0) }
                if parts.count == 2 { size = NSSize(width: parts[0], height: parts[1]) }
            }
            let sidebarWasHidden = model.sidebarHidden
            let calendarMode = model.calendarMode
            // Settings are shared with the installed app; put back what was saved.
            let savedLanguage = UserDefaults.standard.object(forKey: "language")
            model.sidebarHidden = args.contains("--no-sidebar")
            window.setContentSize(size)
            window.center()
            let language = model.language
            for shot in shots {
                shot.prepare(model)
                try? await Task.sleep(for: .seconds(1.6))
                if let data = capture(window) {
                    try? data.write(to: folder.appendingPathComponent("\(shot.name).png"))
                }
            }
            model.language = language
            try? await Task.sleep(for: .seconds(0.5))
            let watcher = model.watcher
            let panels: [(String, AnyView)] = [
                ("menu", AnyView(MenuBarView())),
                ("new-tag", AnyView(NewTagForm().background(Theme.bg))),
                ("new-rule", AnyView(RuleEditor(draft: RuleDraft(tagID: model.tags.first?.id, conditions: [
                    RuleCondition(field: .app, op: .contains, value: "Xcode")])).background(Theme.bg))),
                ("log", AnyView(OfflineForm(stretch: model.gaps.last ?? model.dayInterval).background(Theme.bg))),
                ("start", AnyView(SessionStarter().padding(20).frame(width: 400).background(Theme.bg))),
                ("settings", AnyView(SettingsView())),
            ] + model.tags.prefix(1).map { ("tag-sources", AnyView(TagSourcesSheet(tag: $0))) }
            for (name, view) in panels {
                if let data = await panel(view.environmentObject(model).environmentObject(watcher)) {
                    try? data.write(to: folder.appendingPathComponent("\(name).png"))
                }
            }
            // The setting is kept between launches; leave it as it was found.
            model.sidebarHidden = sidebarWasHidden
            model.calendarMode = calendarMode
            UserDefaults.standard.set(savedLanguage, forKey: "language")
            NSApp.terminate(nil)
        }
    }

    /// A panel or sheet, shown in a window of its own on the menu material.
    private static func panel(_ view: some View) async -> Data? {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        // The system's menu material does not show up in a picture of the view.
        let effect = NSView(frame: NSRect(origin: .zero, size: size))
        host.frame = effect.bounds
        effect.addSubview(host)
        let panel = NSPanel(contentRect: effect.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.contentView = effect
        panel.center()
        panel.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1.2))
        defer { panel.close() }
        guard let rep = effect.bitmapImageRepForCachingDisplay(in: effect.bounds) else { return nil }
        effect.cacheDisplay(in: effect.bounds, to: rep)
        guard let image = rep.cgImage else { return nil }
        // The corners of the real panel, on the grey its material has over a light desktop.
        let size2x = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh), scale = CGFloat(rep.pixelsWide) / size.width
        guard let ctx = CGContext(data: nil, width: rep.pixelsWide, height: rep.pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(origin: .zero, size: size2x)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil))
        ctx.clip()
        ctx.setFillColor(CGColor(gray: 0.94, alpha: 1))
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        return ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// The window as a PNG with rounded corners and a soft shadow around it.
    private static func capture(_ window: NSWindow) -> Data? {
        guard let frame = window.contentView?.superview,
              let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return nil }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        guard let image = rep.cgImage else { return nil }

        let scale = CGFloat(rep.pixelsWide) / frame.bounds.width
        let margin = 56 * scale
        let size = CGSize(width: CGFloat(rep.pixelsWide) + margin * 2, height: CGFloat(rep.pixelsHigh) + margin * 2)
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: margin, y: margin, width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh))
        let shape = CGPath(roundedRect: rect, cornerWidth: 12 * scale, cornerHeight: 12 * scale, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 34 * scale,
                      color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
        ctx.addPath(shape)
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.addPath(shape)
        ctx.clip()
        ctx.draw(image, in: rect)
        ctx.resetClip()
        ctx.addPath(shape)
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.18))
        ctx.setLineWidth(scale)
        ctx.strokePath()

        guard let result = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:])
    }
}
