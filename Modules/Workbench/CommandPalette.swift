import SwiftUI
import Observation
import Core
import DesignSystem
import SettingsStore

/// Une commande de la palette (⇧⌘P).
struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    var shortcut: String?
    var systemImage: String = "command"
    let action: @MainActor () -> Void
}

/// État de la palette : commandes (⇧⌘P) ou ouverture rapide de fichiers (⌘P).
@MainActor
@Observable
final class PaletteModel {
    enum Mode: Equatable { case commands, files }

    var isPresented = false
    var mode: Mode = .commands
    var query = "" { didSet { selection = 0 } }
    var selection = 0
    /// Fichiers du projet (chemins relatifs), chargés à l'ouverture de la palette.
    private(set) var files: [String] = []
    private(set) var filesRoot: URL?
    private var loading: Task<Void, Never>?

    /// Commandes disponibles, fournies par `AppModel`.
    var commandsProvider: @MainActor () -> [PaletteCommand] = { [] }

    /// Ouvre la palette dans ce mode ; la referme si elle y est déjà.
    func toggle(_ mode: Mode, root: URL) {
        if isPresented && self.mode == mode {
            hide()
            return
        }
        self.mode = mode
        query = ""
        isPresented = true
        if mode == .files { loadFiles(in: root) }
    }

    func hide() {
        isPresented = false
        query = ""
    }

    /// Mode réel : en ouverture rapide, « > » au début passe aux commandes.
    var effectiveMode: Mode {
        mode == .files && query.hasPrefix(">") ? .commands : mode
    }

    var effectiveQuery: String {
        mode == .files && query.hasPrefix(">") ? String(query.dropFirst()) : query
    }

    private func loadFiles(in root: URL) {
        guard root != filesRoot || files.isEmpty else { return }
        filesRoot = root
        loading?.cancel()
        loading = Task {
            let found = await Task.detached(priority: .userInitiated) {
                ProjectFiles.allFiles(in: root)
            }.value
            guard !Task.isCancelled else { return }
            files = found
        }
    }

    /// Oublie la liste (projet changé, fichier créé…) : elle sera relue à la prochaine ouverture.
    func invalidateFiles() {
        files = []
        filesRoot = nil
    }
}

/// Une ligne de résultat (commande ou fichier) avec les lettres trouvées.
struct PaletteRow: Identifiable {
    enum Kind { case command(PaletteCommand), file(String) }
    let id: String
    let kind: Kind
    let title: String
    let indices: [Int]
    let score: Int
}

extension PaletteModel {
    /// Résultats triés pour la requête, au plus `limit`.
    func rows(limit: Int = 60) -> [PaletteRow] {
        let query = effectiveQuery
        var rows: [PaletteRow] = []
        switch effectiveMode {
        case .commands:
            for command in commandsProvider() {
                guard let match = FuzzyMatch.match(query, in: command.title) else { continue }
                rows.append(PaletteRow(id: command.id, kind: .command(command), title: command.title,
                                       indices: match.indices, score: match.score))
            }
            // Requête vide : l'ordre du menu est gardé.
            if !query.isEmpty { rows.sort { $0.score > $1.score } }
        case .files:
            for path in files {
                guard let match = FuzzyMatch.match(query, in: path) else { continue }
                rows.append(PaletteRow(id: path, kind: .file(path), title: path,
                                       indices: match.indices, score: match.score))
            }
            if !query.isEmpty { rows.sort { $0.score > $1.score } }
        }
        return Array(rows.prefix(limit))
    }
}

// MARK: - Commandes

extension AppModel {
    /// Les commandes des menus, pour la palette.
    func paletteCommands() -> [PaletteCommand] {
        var list: [PaletteCommand] = []
        func add(_ id: String, _ title: String, _ shortcut: String?, _ image: String,
                 _ action: @escaping @MainActor () -> Void) {
            list.append(PaletteCommand(id: id, title: title, shortcut: shortcut, systemImage: image, action: action))
        }
        let workspace = workspace, live = live, layout = layout, settings = settings, terminals = terminals
        let values = settings.values
        func keys(_ action: ShortcutAction) -> String? { values.shortcutText(action) }

        add("file.open", L("menu.file.open"), keys(.open), "doc") {
            OpenPanels.openAnything(in: workspace) { live.refresh() }
        }
        add("file.openFolder", L("sidebar.openFolder"), keys(.openFolder), "folder") { OpenPanels.openFolder(in: workspace) }
        add("file.quickOpen", L("palette.quickOpen"), keys(.quickOpen), "magnifyingglass") { [weak self] in
            guard let self else { return }
            palette.toggle(.files, root: workspace.projectRoot ?? workspace.directory)
        }
        add("file.save", L("menu.file.save"), keys(.save), "square.and.arrow.down") { workspace.saveAll() }
        if let id = workspace.selectedID {
            add("file.close", L("tab.close"), keys(.closeTab), "xmark") {
                workspace.close(id)
                live.refresh()
            }
        }

        if let document = workspace.selected {
            add("export.html", L("palette.export.html"), keys(.exportHTML), "doc.richtext") { CodeExportPanels.exportHTML(document) }
            add("export.pdf", L("palette.export.pdf"), keys(.exportPDF), "doc.text") { CodeExportPanels.exportPDF(document) }
            add("export.snapshot", L("palette.export.snapshot"), keys(.exportSnapshot), "camera.viewfinder") { [weak self] in self?.presentSnapshot() }
        }
        if workspace.selected != nil {
            add("file.history", L("history.open"), keys(.history), "clock.arrow.circlepath") { [history] in history.show() }
        }

        add("run.run", L("run.run"), keys(.run), "play.fill") { live.runManually() }
        add("run.stop", L("run.stop"), keys(.stop), "stop.fill") { live.stop() }
        add("run.live", L("menu.run.live"), keys(.liveMode), "bolt") { settings.values.liveModeEnabled.toggle() }
        add("packages.open", L("packages.open"), keys(.packages), "shippingbox") { [packages] in packages.present() }
        if tests.isAvailable {
            add("tests.runAll", L("tests.runAll"), keys(.runAllTests), "checkmark.diamond") { [weak self] in self?.runTests() }
            if tests.canRunCurrentFile {
                add("tests.runFile", L("tests.runFile"), keys(.runFileTests), "checkmark.diamond") { [weak self] in
                    self?.runTests(currentFile: true)
                }
            }
        }
        let debugger = debugger
        if workspace.selected?.language == .python, debugger.isAvailable {
            add("debug.start", L("debug.start"), keys(.debugStart), "ant.fill") { [weak self] in self?.startDebugging() }
        }
        if debugger.isPaused {
            add("debug.continue", L("debug.continue"), keys(.debugContinue), "play.fill") { debugger.send(.resume) }
            add("debug.stepOver", L("debug.stepOver"), keys(.stepOver), "arrow.turn.down.right") { debugger.send(.stepOver) }
            add("debug.stepInto", L("debug.stepInto"), keys(.stepInto), "arrow.down.to.line") { debugger.send(.stepInto) }
            add("debug.stepOut", L("debug.stepOut"), keys(.stepOut), "arrow.up.to.line") { debugger.send(.stepOut) }
        }
        if debugger.isActive {
            add("debug.stop", L("debug.stop"), keys(.debugStop), "stop.fill") { debugger.stop() }
        }

        add("view.sidebar", L("toolbar.sidebar"), keys(.toggleSidebar), "sidebar.left") { layout.layout.showSidebar.toggle() }
        add("view.code", L("center.code"), keys(.toggleCode), "chevron.left.forwardslash.chevron.right") { layout.layout.showCode.toggle() }
        add("view.preview", L("toolbar.preview"), keys(.togglePreview), "eye") { layout.layout.showPreview.toggle() }
        add("view.bottom", L("toolbar.bottom"), keys(.toggleBottomPanel), "rectangle.bottomthird.inset.filled") {
            layout.layout.showBottomPanel.toggle()
        }
        if settings.values.aiEnabled {
            add("view.ai", L("toolbar.ai"), keys(.toggleAI), "sparkles") { layout.layout.showAIPanel.toggle() }
        }
        add("view.focus", L(layout.isFocusMode ? "focus.exit" : "focus.mode"), keys(.focusMode),
            "arrow.up.left.and.arrow.down.right") { layout.toggleFocusMode() }
        if !workspace.splittableDocuments.isEmpty {
            add("view.split", L(workspace.splitID == nil ? "editor.split" : "editor.split.close"), keys(.splitEditor),
                "rectangle.split.2x1") { workspace.toggleSplit() }
        }
        for (index, preset) in LayoutPreset.allCases.enumerated() {
            add("layout.\(preset.rawValue)", L("palette.layout \(presetTitle(preset))"), "⌃⌘\(index + 1)",
                presetIcon(preset)) { layout.apply(preset) }
        }
        add("terminal.new", L("palette.newTerminal"), nil, "terminal") {
            _ = terminals.newTab()
            layout.layout.showBottomPanel = true
        }
        if git.isGitAvailable {
            let git = git
            add("git.show", L("palette.git.show"), nil, "arrow.triangle.branch") {
                git.showsPanel = true
                layout.layout.showSidebar = true
            }
            if git.isRepository {
                add("git.commit", L("palette.git.commit"), nil, "checkmark.circle") {
                    git.showsPanel = true
                    layout.layout.showSidebar = true
                    if git.canCommit { git.commit() }
                }
                add("git.stageAll", L("palette.git.stageAll"), nil, "plus.circle") { git.stageAll() }
                add("git.refresh", L("palette.git.refresh"), nil, "arrow.clockwise") { git.scheduleRefresh(after: .zero) }
            }
        }
        return list
    }
}

func presetTitle(_ preset: LayoutPreset) -> String {
    switch preset {
    case .codeAndPreview: L("layout.codeAndPreview")
    case .codeOnly: L("layout.codeOnly")
    case .previewFullscreen: L("layout.previewFullscreen")
    case .lesson: L("layout.lesson")
    }
}

// MARK: - Vue

/// Palette en verre, en haut au centre de la fenêtre.
struct CommandPaletteView: View {
    @Environment(PaletteModel.self) private var palette
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(LiveCoordinator.self) private var live
    @Environment(\.openSettings) private var openSettings
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var palette = palette
        let rows = rowsWithSettings()
        let selection = min(palette.selection, max(rows.count - 1, 0))

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: palette.effectiveMode == .commands ? "command" : "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    palette.mode == .files ? L("palette.placeholder.files") : L("palette.placeholder.commands"),
                    text: $palette.query
                )
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($focused)
                .onSubmit { run(rows, at: selection) }
                .onKeyPress(.downArrow) {
                    palette.selection = min(selection + 1, max(rows.count - 1, 0))
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    palette.selection = max(selection - 1, 0)
                    return .handled
                }
                .onKeyPress(.escape) {
                    palette.hide()
                    return .handled
                }
            }
            .padding(12)

            Divider()

            if rows.isEmpty {
                Text(l: palette.effectiveMode == .files && palette.files.isEmpty && palette.query.isEmpty
                     ? "palette.loading" : "palette.empty")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(16)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                rowView(row, selected: index == selection)
                                    .id(row.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { run(rows, at: index) }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 340)
                    .onChange(of: selection) { _, new in
                        guard rows.indices.contains(new) else { return }
                        proxy.scrollTo(rows[new].id)
                    }
                }
            }
        }
        .frame(width: 560)
        .glassPanel()
        .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
        .onAppear { focused = true }
    }

    @ViewBuilder
    private func rowView(_ row: PaletteRow, selected: Bool) -> some View {
        HStack(spacing: 10) {
            switch row.kind {
            case .command(let command):
                Image(systemName: command.systemImage)
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                highlighted(row.title, row.indices)
                Spacer()
                if let shortcut = command.shortcut {
                    Text(verbatim: shortcut)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            case .file(let path):
                Image(systemName: "doc.text")
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                highlighted(path, row.indices)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(selected ? Color.accentColor.opacity(0.25) : .clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    /// Le texte avec les lettres trouvées en gras.
    private func highlighted(_ text: String, _ indices: [Int]) -> Text {
        var attributed = AttributedString()
        let marked = Set(indices)
        for (offset, character) in text.enumerated() {
            var piece = AttributedString(String(character))
            if marked.contains(offset) {
                piece.inlinePresentationIntent = .stronglyEmphasized
                piece.foregroundColor = .accentColor
            }
            attributed.append(piece)
        }
        return Text(attributed)
    }

    /// Les commandes de l'app, plus « Réglages… » (qui demande l'environnement SwiftUI).
    private func rowsWithSettings() -> [PaletteRow] {
        var rows = palette.rows()
        guard palette.effectiveMode == .commands else { return rows }
        let title = L("palette.settings")
        if let match = FuzzyMatch.match(palette.effectiveQuery, in: title) {
            let command = PaletteCommand(id: "app.settings", title: title, shortcut: "⌘,", systemImage: "gearshape") {
                openSettings()
            }
            rows.append(PaletteRow(id: command.id, kind: .command(command), title: title,
                                   indices: match.indices, score: match.score))
            if !palette.effectiveQuery.isEmpty { rows.sort { $0.score > $1.score } }
        }
        return rows
    }

    private func run(_ rows: [PaletteRow], at index: Int) {
        guard rows.indices.contains(index) else { return }
        let row = rows[index]
        palette.hide()
        switch row.kind {
        case .command(let command):
            command.action()
        case .file(let path):
            guard let root = palette.filesRoot else { return }
            if workspace.open(root.appending(path: path)) {
                live.refresh()
            }
        }
    }
}
