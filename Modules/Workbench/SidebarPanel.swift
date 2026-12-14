import SwiftUI
import AppKit
import DesignSystem
import Core
import GitKit

/// Barre latérale : explorateur du projet ouvert.
struct SidebarPanel: View {
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(LiveCoordinator.self) private var live
    @Environment(GitModel.self) private var git
    @ViewState private var prompt: NamePrompt?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            modePicker
            switch git.sidebarMode {
            case .git:
                PanelHeader(systemImage: "arrow.triangle.branch", title: Text(l: "git.title")) {
                    if git.isRepository {
                        headerButton("arrow.clockwise", help: "git.refresh") { git.scheduleRefresh(after: .zero) }
                    }
                }
                GitPanel()
            case .lessons:
                PanelHeader(systemImage: "graduationcap", title: Text(l: "lessons.title"))
                LessonsListView()
            case .explorer:
                explorer
            }
        }
        .glassPanel()
        .alert(
            prompt.map { Text(L($0.titleKey)) } ?? Text(verbatim: ""),
            isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
            presenting: prompt
        ) { current in
            TextField(text: Binding(get: { prompt?.name ?? "" }, set: { prompt?.name = $0 })) {
                Text(l: "file.name")
            }
            Button { commit(current) } label: { Text(L(current.confirmKey)) }
            Button(role: .cancel) { prompt = nil } label: { Text(l: "common.cancel") }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 4) {
            modeButton(.explorer, systemImage: "folder", title: "sidebar.explorer", badge: 0)
            modeButton(.git, systemImage: "arrow.triangle.branch", title: "git.title", badge: git.changeCount)
            modeButton(.lessons, systemImage: "graduationcap", title: "lessons.title", badge: 0)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }

    private func modeButton(_ mode: SidebarMode, systemImage: String, title: String.LocalizationValue, badge: Int) -> some View {
        let selected = git.sidebarMode == mode
        return Button {
            git.sidebarMode = mode
        } label: {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                Text(L(title))
                if badge > 0 {
                    Text(verbatim: badge > 99 ? "99+" : "\(badge)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.25)))
                }
            }
            .font(.callout.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? .primary : .secondary)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var explorer: some View {
            PanelHeader(systemImage: "folder", title: headerTitle) {
                if let root = workspace.projectRoot {
                    HStack(spacing: 2) {
                        headerButton("doc.badge.plus", help: "file.new") { prompt = .newFile(in: root) }
                        headerButton("folder.badge.plus", help: "file.newFolder") { prompt = .newFolder(in: root) }
                        headerButton("arrow.clockwise", help: "sidebar.refresh") { workspace.reloadTree() }
                        projectMenu
                    }
                }
            }
            if let root = workspace.projectRoot {
                ProjectTreeList(root: root, prompt: $prompt)
            } else {
                emptyState
            }
    }

    private var headerTitle: Text {
        if let root = workspace.projectRoot { Text(verbatim: root.lastPathComponent) } else { Text(l: "sidebar.title") }
    }

    private func headerButton(_ systemImage: String, help: String.LocalizationValue, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(L(help))
        .accessibilityLabel(Text(L(help)))
    }

    private var projectMenu: some View {
        Menu {
            Button { OpenPanels.openFolder(in: workspace) } label: { Text(l: "sidebar.openFolder") }
            recentMenu
            Divider()
            if let root = workspace.projectRoot {
                Button { NSWorkspace.shared.activateFileViewerSelecting([root]) } label: { Text(l: "file.revealInFinder") }
            }
            Button { workspace.closeProject(); live.refresh() } label: { Text(l: "sidebar.closeProject") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("sidebar.more"))
    }

    @ViewBuilder
    private var recentMenu: some View {
        let recents = workspace.recentProjects.filter { $0 != workspace.projectRoot }
        if !recents.isEmpty {
            Menu {
                ForEach(recents, id: \.self) { url in
                    Button { workspace.openProject(url) } label: { Text(verbatim: url.lastPathComponent) }
                }
                Divider()
                Button { workspace.forgetRecentProjects() } label: { Text(l: "sidebar.recent.clear") }
            } label: { Text(l: "sidebar.recent") }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            ContentUnavailableView {
                Label { Text(l: "sidebar.empty.title") } icon: { Image(systemName: "folder.badge.questionmark") }
            } description: {
                Text(l: "sidebar.empty.message")
            } actions: {
                Button { OpenPanels.openFolder(in: workspace) } label: { Text(l: "sidebar.openFolder") }
                    .buttonStyle(.borderedProminent)
            }
            .fixedSize(horizontal: false, vertical: true)
            if !workspace.recentProjects.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l: "sidebar.recent").font(.caption).foregroundStyle(.secondary)
                    ForEach(workspace.recentProjects, id: \.self) { url in
                        Button { workspace.openProject(url) } label: {
                            Label { Text(verbatim: url.lastPathComponent) } icon: { Image(systemName: "folder") }
                        }
                        .buttonStyle(.link)
                        .help(url.path)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
            }
            Spacer(minLength: 0)
        }
    }

    private func commit(_ current: NamePrompt) {
        let name = prompt?.name ?? current.name
        prompt = nil
        switch current.kind {
        case .newFile(let directory):
            workspace.tree.expand(directory)
            workspace.createItem(named: name, in: directory, isDirectory: false)
            live.refresh()
        case .newFolder(let directory):
            workspace.tree.expand(directory)
            workspace.createItem(named: name, in: directory, isDirectory: true)
        case .rename(let url):
            workspace.rename(url, to: name)
        }
    }
}

/// Demande de nom (nouveau fichier, nouveau dossier, renommage).
struct NamePrompt: Equatable {
    enum Kind: Equatable {
        case newFile(URL), newFolder(URL), rename(URL)
    }
    var kind: Kind
    var name: String

    static func newFile(in directory: URL) -> NamePrompt { NamePrompt(kind: .newFile(directory), name: "") }
    static func newFolder(in directory: URL) -> NamePrompt { NamePrompt(kind: .newFolder(directory), name: "") }
    static func rename(_ url: URL) -> NamePrompt { NamePrompt(kind: .rename(url), name: url.lastPathComponent) }

    var titleKey: String.LocalizationValue {
        switch kind {
        case .newFile: "file.new"
        case .newFolder: "file.newFolder"
        case .rename: "file.rename"
        }
    }

    var confirmKey: String.LocalizationValue {
        switch kind {
        case .newFile, .newFolder: "file.create"
        case .rename: "file.rename.confirm"
        }
    }
}

/// Liste des fichiers et dossiers visibles.
private struct ProjectTreeList: View {
    let root: URL
    @Binding var prompt: NamePrompt?
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(LiveCoordinator.self) private var live
    @Environment(GitModel.self) private var git

    var body: some View {
        let rows = workspace.tree.rows(root: root)
        let selectedURL = workspace.selected?.url
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    ProjectRow(
                        row: row,
                        isExpanded: workspace.tree.isExpanded(row.item.url),
                        isSelected: row.item.url == selectedURL,
                        gitChange: row.item.isDirectory ? nil : git.change(for: row.item.url),
                        folderChanged: row.item.isDirectory && git.folderHasChanges(row.item.url)
                    )
                    .onTapGesture { activate(row.item) }
                    .contextMenu { menu(for: row.item) }
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
        }
        .contextMenu { folderActions(in: root) }
        .overlay {
            if rows.isEmpty {
                Text(l: "sidebar.folderEmpty").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func activate(_ item: ProjectItem) {
        if item.isDirectory {
            workspace.tree.toggle(item.url)
        } else {
            OpenPanels.openFile(item.url, in: workspace)
            live.refresh()
        }
    }

    @ViewBuilder
    private func menu(for item: ProjectItem) -> some View {
        if item.isDirectory {
            folderActions(in: item.url)
        } else {
            Button { OpenPanels.openFile(item.url, in: workspace); live.refresh() } label: { Text(l: "file.open") }
            Button { NSWorkspace.shared.open(item.url) } label: { Text(l: "file.openWithDefault") }
            Divider()
            folderActions(in: item.url.deletingLastPathComponent())
        }
        Divider()
        Button { prompt = .rename(item.url) } label: { Text(l: "file.rename") }
        Button { copyPath(item.url) } label: { Text(l: "file.copyPath") }
        Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: { Text(l: "file.revealInFinder") }
        Divider()
        Button(role: .destructive) {
            workspace.moveToTrash(item.url)
            live.refresh()
        } label: { Text(l: "file.trash") }
    }

    @ViewBuilder
    private func folderActions(in directory: URL) -> some View {
        Button { prompt = .newFile(in: directory) } label: { Text(l: "file.new") }
        Button { prompt = .newFolder(in: directory) } label: { Text(l: "file.newFolder") }
    }

    private func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }
}

private struct ProjectRow: View {
    let row: ProjectTree.Row
    let isExpanded: Bool
    let isSelected: Bool
    var gitChange: GitFileChange?
    var folderChanged = false

    var body: some View {
        HStack(spacing: 5) {
            Group {
                if row.item.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 10)
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(iconColor)
                .frame(width: 18)
            Text(verbatim: row.item.name)
                .font(.callout)
                .foregroundStyle(gitChange.map { GitColors.color(for: $0.displayKind) } ?? .primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let gitChange {
                GitBadge(kind: gitChange.displayKind)
            } else if folderChanged {
                Circle()
                    .fill(Color.orange.opacity(0.8))
                    .frame(width: 6, height: 6)
                    .padding(.trailing, 3)
                    .accessibilityLabel(Text(l: "git.folderChanged"))
            }
        }
        .padding(.leading, CGFloat(row.depth) * 14 + 4)
        .padding(.trailing, 6)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : .clear)
        )
        .contentShape(Rectangle())
        .help(row.item.url.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(row.item.isDirectory ? Text(l: isExpanded ? "a11y.expanded" : "a11y.collapsed") : Text(verbatim: ""))
    }

    private var icon: String {
        if row.item.isDirectory { return isExpanded ? "folder.fill" : "folder" }
        switch DocumentLanguage(fileName: row.item.name) {
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .html: return "globe"
        case .notebook: return "book.pages"
        case .other:
            switch (row.item.name as NSString).pathExtension.lowercased() {
            case "png", "jpg", "jpeg", "gif", "svg", "webp", "heic": return "photo"
            case "md", "txt": return "doc.plaintext"
            case "json", "toml", "yaml", "yml": return "curlybraces"
            case "css": return "paintbrush"
            case "js", "ts": return "j.square"
            default: return "doc"
            }
        }
    }

    private var iconColor: Color {
        if row.item.isDirectory { return .accentColor }
        switch DocumentLanguage(fileName: row.item.name) {
        case .python: return .yellow
        case .html: return .orange
        case .notebook: return .orange
        case .other: return .secondary
        }
    }
}

/// En-tête commun aux panneaux.
struct PanelHeader<Trailing: View>: View {
    let systemImage: String
    let title: Text
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).foregroundStyle(.secondary)
            title.font(.headline)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(systemImage: String, title: Text) {
        self.init(systemImage: systemImage, title: title) { EmptyView() }
    }
}
