import SwiftUI
import TraceCore

/// Every project of the last weeks: found by folder, and put right by hand.
struct ProjectsSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var rows: [Row] = []
    @State private var adding = false
    @State private var renaming: Row?
    @State private var addingSite: Row?

    struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        let seconds: TimeInterval
        let sites: [String]
        /// Projects counted as part of this one.
        let parts: [String]
    }

    var body: some View {
        Card(padding: EdgeInsets(top: 6, leading: 20, bottom: 2, trailing: 20)) {
            VStack(alignment: .leading, spacing: 0) {
                if rows.isEmpty {
                    Text(L("No projects in the last 30 days.")).foregroundStyle(Theme.muted).padding(.vertical, 14)
                }
                ForEach(rows) { row in
                    line(row)
                    Hairline()
                }
                Button { adding = true } label: { Label(L("New project"), systemImage: "plus") }.buttonStyle(.trLink).padding(.vertical, 12)
            }
        }
        .sheet(isPresented: $adding) { ProjectNameEditor(id: nil, name: "").environmentObject(model) }
        .sheet(item: $renaming) { ProjectNameEditor(id: $0.id, name: $0.name).environmentObject(model) }
        .sheet(item: $addingSite) { ProjectSiteForm(id: $0.id, name: $0.name).environmentObject(model) }
        .task(id: model.revision) { rows = load() }
    }

    private func line(_ row: Row) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: row.id.hasPrefix("/") ? "folder.fill" : "tray.full.fill").foregroundStyle(Theme.muted).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(row.name).fontWeight(.semibold).lineLimit(1)
                    if row.id.hasPrefix("/") {
                        Text(Analyzer.abbreviate(row.id)).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head)
                    }
                }
                if !row.sites.isEmpty || !row.parts.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(row.sites, id: \.self) { site in
                            chip(site, symbol: "globe", remove: String(format: L("Remove %@"), site)) { model.setProject(nil, forSite: site) }
                        }
                        ForEach(row.parts, id: \.self) { part in
                            chip((part as NSString).lastPathComponent, symbol: "arrow.triangle.merge", remove: L("Separate again")) {
                                model.mergeProject(part, into: nil)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            Text(row.seconds >= 60 ? Fmt.duration(row.seconds) : "–").foregroundStyle(Theme.muted)
                .help(L("In the last 30 days"))
            Menu {
                Button(L("Rename…")) { renaming = row }
                Button(L("Add a site…")) { addingSite = row }
                ProjectMergeMenu(id: row.id, others: rows.filter { $0.id != row.id }.map { ($0.id, $0.name) })
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.muted)
                    .frame(width: 28, height: 28).background(Theme.fill, in: Circle()).contentShape(Circle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(String(format: L("Edit project %@"), row.name))
        }
        .padding(.vertical, 10)
    }

    private func chip(_ text: String, symbol: String, remove: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
            Text(text).lineLimit(1)
            Button(action: action) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 18, height: 18) }
                .buttonStyle(.plain).help(remove).accessibilityLabel(remove)
        }
        .font(TypeScale.caption).foregroundStyle(Theme.muted)
        .padding(.leading, 8).padding(.trailing, 2).frame(height: 22)
        .background(Theme.fill, in: Capsule())
    }

    private func load() -> [Row] {
        let events = model.recentEvents()
        guard let start = events.map(\.start).min(), let end = events.map(\.end).max(), start < end else { return own([:]) }
        let totals = Analyzer.report(events, in: DateInterval(start: start, end: end), tagger: model.tagger, projects: model.projects).projects
        return own(Dictionary(uniqueKeysWithValues: totals.map { ($0.id, $0.seconds) }))
    }

    /// Projects with time, plus those the user touched and has not used lately.
    private func own(_ seconds: [String: TimeInterval]) -> [Row] {
        let infos = (try? model.store.projectInfos()) ?? [], sites = (try? model.store.projectSites()) ?? []
        let ids = Set(seconds.keys).union(infos.map { $0.into ?? $0.id }).union(sites.map { model.projects.named(id: $0.project).id })
        return ids.map { id in
            Row(id: id, name: model.projects.named(id: id).name, seconds: seconds[id] ?? 0,
                sites: sites.filter { model.projects.named(id: $0.project).id == id }.map(\.host),
                parts: infos.filter { $0.into != nil && model.projects.named(id: $0.id).id == id }.map(\.id).sorted())
        }
        .sorted { ($0.seconds, $1.name) > ($1.seconds, $0.name) }
    }
}

/// Counts one project as part of another.
struct ProjectMergeMenu: View {
    @EnvironmentObject private var model: AppModel
    let id: String
    /// The projects to choose from; by default those of the day.
    var others: [(id: String, name: String)]?

    var body: some View {
        let choices = others ?? model.dayReport.projects.filter { $0.id != id }.map { ($0.id, $0.label) }
        Menu(L("Count it as part of")) {
            ForEach(choices, id: \.id) { choice in Button(choice.name) { model.mergeProject(id, into: choice.id) } }
        }
        .disabled(choices.isEmpty)
    }
}

/// Gives a site to a project.
struct ProjectSiteMenu: View {
    @EnvironmentObject private var model: AppModel
    let site: String

    var body: some View {
        let projects = model.dayReport.projects
        Menu(L("Count towards project")) {
            ForEach(projects) { project in Button(project.label) { model.setProject(project.id, forSite: site) } }
            if !projects.isEmpty { Divider() }
            Button(L("Manage projects")) { model.tagSection = .projects; model.pane = .tags }
        }
    }
}

/// Names a project, new or known.
struct ProjectNameEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Nil makes a new one.
    let id: String?
    @State var name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(id == nil ? L("New project") : L("Rename project")).font(.system(size: 17, weight: .semibold))
            TextField(id.map { ($0 as NSString).lastPathComponent } ?? L("Name"), text: $name).textFieldStyle(.roundedBorder).controlSize(.large)
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) {
                    if let id { model.renameProject(id, to: name) } else { model.addProject(named: name) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(id == nil && name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 360)
    }
}

private struct ProjectSiteForm: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let id: String
    let name: String
    @State private var site = ""

    /// Sites seen lately that match what is typed.
    private var known: [String] {
        let hosts = model.events.compactMap(\.host)
        return Array(Set(hosts)).filter { site.isEmpty || $0.localizedCaseInsensitiveContains(site) }.sorted().prefix(8).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(format: L("Add a site to %@"), name)).font(.system(size: 17, weight: .semibold))
            TextField("github.com/me/app", text: $site).textFieldStyle(.roundedBorder).controlSize(.large)
            if !known.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(known, id: \.self) { host in
                        Button(host) { site = host }.buttonStyle(TRButtonStyle(kind: .bordered, height: 24)).font(TypeScale.caption)
                    }
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Add")) { model.setProject(id, forSite: site); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(SourcePicker.clean(site).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 400)
    }
}
