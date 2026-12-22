import SwiftUI
import TraceCore

/// What kind of app something is, as macOS files it, in words people use.
enum AppCategory {
    static let prefix = "public.app-category."
    static let common = ["developer-tools", "productivity", "business", "education", "reference", "graphics-design",
                         "photography", "video", "music", "entertainment", "games", "social-networking", "news",
                         "finance", "utilities", "lifestyle", "healthcare-fitness", "medical", "sports", "travel", "weather", "books"]

    static func name(_ value: String) -> String {
        let key = value.replacingOccurrences(of: prefix, with: "")
        switch key {
        case "developer-tools": return L("Developer tools")
        case "productivity": return L("Productivity")
        case "business": return L("Business")
        case "education": return L("Education")
        case "reference": return L("Reference")
        case "graphics-design": return L("Graphics and design")
        case "photography": return L("Photography")
        case "video": return L("Video")
        case "music": return L("Music")
        case "entertainment": return L("Entertainment")
        case "games": return L("Games")
        case "social-networking": return L("Social networking")
        case "news": return L("News")
        case "finance": return L("Finance")
        case "utilities": return L("Utilities")
        case "lifestyle": return L("Lifestyle")
        case "healthcare-fitness": return L("Health and fitness")
        case "medical": return L("Medical")
        case "sports": return L("Sports")
        case "travel": return L("Travel")
        case "weather": return L("Weather")
        case "books": return L("Books")
        default: return key.replacingOccurrences(of: "-", with: " ")
        }
    }
}

extension RuleCondition {
    /// Names for the preset apps, used when the app is not installed.
    private static let knownApps = [
        "com.figma.Desktop": "Figma", "company.thebrowser.Browser": "Arc", "com.bohemiancoding.sketch3": "Sketch",
        "com.googlecode.iterm2": "iTerm", "com.tinyspeck.slackmacgap": "Slack", "com.tencent.xinWeChat": "WeChat",
        "us.zoom.xos": "Zoom", "com.microsoft.teams2": "Teams", "com.electron.lark": "Lark",
        "com.valvesoftware.steam": "Steam", "com.epicgames.EpicGamesLauncher": "Epic Games",
        "org.mozilla.firefox": "Firefox", "com.kingsoft.wpsoffice.mac": "WPS Office", "dev.zed.Zed": "Zed",
        "com.brave.Browser": "Brave", "net.battle.app": "Battle.net", "com.mojang.minecraftlauncher": "Minecraft",
        "com.todesktop.230313mzl4w4u92": "Cursor", "com.tencent.qq": "QQ", "com.tencent.meeting": "Tencent Meeting",
        "com.microsoft.VSCode": "VS Code", "com.apple.MobileSMS": "Messages", "dev.warp.Warp-Stable": "Warp",
        "com.sublimetext.4": "Sublime Text", "net.kovidgoyal.kitty": "kitty", "com.mitchellh.ghostty": "Ghostty",
        "com.postmanlabs.mac": "Postman", "com.navicat.NavicatPremium": "Navicat Premium", "com.termius-dmg.mac": "Termius",
        "com.github.GitHubClient": "GitHub Desktop", "com.docker.docker": "Docker", "com.tinyapp.TablePlus": "TablePlus",
        "com.google.android.studio": "Android Studio", "com.mongodb.compass": "MongoDB Compass", "org.gnu.Emacs": "Emacs",
        "app.zen-browser.zen": "Zen", "com.kagi.kagimacOS": "Orion", "com.duckduckgo.macos.browser": "DuckDuckGo",
        "com.operasoftware.Opera": "Opera", "com.vivaldi.Vivaldi": "Vivaldi", "com.microsoft.edgemac": "Edge",
        "com.google.Chrome": "Chrome", "com.google.Chrome.canary": "Chrome Canary", "org.chromium.Chromium": "Chromium",
        "com.adobe.Photoshop": "Photoshop", "com.adobe.illustrator": "Illustrator", "com.adobe.InDesign": "InDesign",
        "com.adobe.AfterEffects": "After Effects", "com.adobe.PremierePro": "Premiere Pro", "com.adobe.Acrobat.Pro": "Acrobat",
        "com.blackmagic-design.DaVinciResolve": "DaVinci Resolve", "com.jgraph.drawio.desktop": "draw.io",
        "com.pixelmatorteam.pixelmator.x": "Pixelmator Pro", "com.seriflabs.affinitydesigner2": "Affinity Designer",
        "com.seriflabs.affinityphoto2": "Affinity Photo", "com.alibaba.DingTalkMac": "DingTalk", "com.bytedance.macos.feishu": "Feishu",
        "com.tencent.WeWorkMac": "WeCom", "com.tencent.QQMusicMac": "QQ Music", "com.netease.163music": "NetEase Music",
        "com.netease.macmail": "NetEase Mail", "com.microsoft.Outlook": "Outlook", "com.readdle.smartemail-Mac": "Spark",
        "com.readdle.PDFExpert-Mac": "PDF Expert", "com.culturedcode.ThingsMac": "Things", "com.todoist.mac.Todoist": "Todoist",
        "com.lukilabs.lukiapp": "Craft", "com.evernote.Evernote": "Evernote", "com.microsoft.onenote.mac": "OneNote",
        "com.microsoft.Word": "Word", "com.microsoft.Excel": "Excel", "com.microsoft.Powerpoint": "PowerPoint",
        "com.hnc.Discord": "Discord", "com.skype.skype": "Skype", "net.whatsapp.WhatsApp": "WhatsApp", "ru.keepcoder.Telegram": "Telegram",
        "com.spotify.client": "Spotify", "com.colliderli.iina": "IINA", "org.videolan.vlc": "VLC", "md.obsidian": "Obsidian",
        "notion.id": "Notion", "org.zotero.zotero": "Zotero", "net.ankiweb.dtop": "Anki", "edu.bibdesk": "BibDesk",
        "com.gog.galaxy": "GOG Galaxy", "com.riotgames.RiotGames.RiotClientUx": "Riot Client",
    ]
    /// Last parts of bundle identifiers that say nothing about the app.
    private static let vague: Set<String> = ["mac", "macos", "osx", "desktop", "app", "client", "application"]

    /// The value in a readable form: categories in words, bundle identifiers
    /// as the app's name.
    var shortValue: String {
        switch field {
        case .category: return AppCategory.name(value)
        case .path: return Analyzer.abbreviate(value)
        case .app:
            if let installed = InstalledNames.name(of: value) { return installed }
            if let known = Self.knownApps[value] { return known }
            // "com.sublimetext.4" is Sublimetext, "com.acme.notes.mac" is Notes.
            var parts = value.split(separator: ".").map(String.init)
            while parts.count > 2, let last = parts.last, last.allSatisfy(\.isNumber) || Self.vague.contains(last.lowercased()) {
                parts.removeLast()
            }
            guard let last = parts.last else { return value }
            return parts.count > 1 ? last.prefix(1).uppercased() + last.dropFirst() : last
        default: return value
        }
    }

    /// "App is Xcode".
    var sentence: String { "\(field.displayName) \(op.displayName) \(shortValue)" }
}

/// Names of the apps on this Mac. Asking the system takes a moment, and the
/// Rules page shows dozens.
private enum InstalledNames {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: String?] = [:]

    static func name(of bundleID: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let name = known[bundleID] { return name }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
        known[bundleID] = .some(name)
        return name
    }
}

extension Rule {
    var shortValue: String { RuleCondition(field: field, op: op, value: value).shortValue }
    var sentence: String { conditions.map(\.sentence).joined(separator: " " + L("and") + " ") }
}

/// Writes or changes one rule, and shows what it would do before it is saved.
struct RuleEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: RuleDraft
    @State private var recent: [ActivityEvent] = []
    @State private var preview: Analyzer.RulePreview?

    private var isComplete: Bool {
        draft.tagID != nil && !draft.conditions.isEmpty
            && draft.conditions.allSatisfy { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(draft.ruleID == nil ? L("New rule") : L("Change rule")).font(.system(size: 17, weight: .semibold))
            VStack(alignment: .leading, spacing: 8) {
                Text(draft.conditions.count > 1 ? L("When all of these are true") : L("When"))
                    .font(TypeScale.caption).foregroundStyle(Theme.muted)
                ForEach(draft.conditions.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        ConditionFields(condition: $draft.conditions[index], apps: recentApps)
                        if draft.conditions.count > 1 {
                            IconButton(symbol: "minus.circle", label: L("Remove condition")) { draft.conditions.remove(at: index) }
                        }
                    }
                }
                Button { draft.conditions.append(RuleCondition(field: .title, op: .contains, value: "")) } label: {
                    Label(L("And also…"), systemImage: "plus")
                }
                .buttonStyle(.trLink)
                .help(L("The rule then applies only where every condition is met"))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Tag it as")).font(TypeScale.caption).foregroundStyle(Theme.muted)
                FlowLayout(spacing: 6) {
                    ForEach(model.tags.filter { $0.enabled || $0.id == draft.tagID }) { tag in
                        TagChoice(tag: tag, isOn: tag.id == draft.tagID) { draft.tagID = tag.id }
                    }
                }
            }
            effect
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) {
                    var tidy = draft
                    for index in tidy.conditions.indices {
                        tidy.conditions[index].value = tidy.conditions[index].value.trimmingCharacters(in: .whitespaces)
                    }
                    model.save(tidy)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isComplete)
            }
        }
        .padding(24)
        .frame(width: 580)
        .font(.system(size: 13))
        .foregroundStyle(Theme.ink)
        .onAppear {
            recent = model.recentEvents()
            if draft.tagID == nil { draft.tagID = model.openTag }
        }
        .task(id: "\(draft.conditions)\(draft.tagID ?? 0)\(recent.count)") {
            // Typing changes the rule with every letter; wait for a pause.
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            preview = isComplete ? Analyzer.preview(draft.conditions, tagID: draft.tagID ?? 0, on: recent, tagger: model.tagger) : nil
        }
    }

    /// Apps of the last weeks, most used first.
    private var recentApps: [(id: String, name: String)] {
        var seconds: [String: TimeInterval] = [:], names: [String: String] = [:]
        for event in recent where !event.isOffline {
            seconds[event.bundleID, default: 0] += event.duration
            names[event.bundleID] = event.appName
        }
        return seconds.sorted { $0.value > $1.value }.prefix(30).map { ($0.key, names[$0.key] ?? $0.key) }
    }

    /// What the rule would have done to the last thirty days.
    private var effect: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L("In the last 30 days"), systemImage: "eye").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            if let preview {
                if preview.count == 0 {
                    Text(L("Nothing recorded matches this."))
                } else {
                    Text(String(format: L("%1$@ match, %2$@ in total."), Fmt.records(preview.count), Fmt.duration(preview.seconds)))
                        .fontWeight(.medium)
                    Text(preview.changed >= 60 ? String(format: L("%@ of it would get another tag."), Fmt.duration(preview.changed))
                         : L("Nothing would change: it has this tag already, or one that comes first."))
                        .foregroundStyle(Theme.muted)
                    ForEach(preview.examples.prefix(3)) { item in
                        HStack {
                            Text(item.label).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 12)
                            Text(Fmt.duration(item.seconds))
                        }
                        .font(TypeScale.caption).foregroundStyle(Theme.muted)
                    }
                }
            } else {
                Text(L("Fill in the rule to see what it applies to.")).foregroundStyle(Theme.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 164, alignment: .topLeading)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Field, comparison and value of one condition, as inline controls.
private struct ConditionFields: View {
    @Binding var condition: RuleCondition
    let apps: [(id: String, name: String)]

    var body: some View {
        HStack(spacing: 6) {
            Picker(L("Field"), selection: Binding(get: { condition.field }, set: { field in
                guard field != condition.field else { return }
                condition = RuleCondition(field: field, op: field == .category ? .equals : (field == .path ? .hasPrefix : .contains),
                                          value: field == .category ? AppCategory.prefix + AppCategory.common[0] : "")
            })) {
                ForEach(RuleField.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            if condition.field == .category {
                Picker(L("App category"), selection: $condition.value) {
                    ForEach(AppCategory.common, id: \.self) { Text(AppCategory.name($0)).tag(AppCategory.prefix + $0) }
                    if !AppCategory.common.contains(where: { AppCategory.prefix + $0 == condition.value }) {
                        Text(AppCategory.name(condition.value)).tag(condition.value)
                    }
                }
                .labelsHidden()
                Spacer(minLength: 0)
            } else {
                Picker(L("Match"), selection: $condition.op) {
                    ForEach(RuleOp.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                TextField(condition.field.placeholder, text: $condition.value).textFieldStyle(.roundedBorder)
                    .help(condition.field == .app && condition.op == .equals ? condition.shortValue : "")
                if condition.field == .app, !apps.isEmpty {
                    Menu {
                        ForEach(apps, id: \.id) { app in
                            Button(app.name) { condition = RuleCondition(field: .app, op: .equals, value: app.id) }
                        }
                    } label: { Text(L("Choose…")) }
                    .fixedSize()
                    .help(L("Apps used in the last weeks"))
                }
            }
        }
    }
}
