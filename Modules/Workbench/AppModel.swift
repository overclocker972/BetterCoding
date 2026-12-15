public import SwiftUI
public import SettingsStore
public import LivePreview
public import TerminalKit
import DesignSystem
import SystemMonitor
import AIEngine
import MusicControl
import AppKit
import Execution

/// Racine de l'état de l'app : créée une fois, partagée par toutes les fenêtres.
@MainActor
public final class AppModel {
    public let settings: AppSettings
    public let layout: LayoutStore
    public let workspace: WorkspaceSession
    public let preview: PreviewSession
    public let terminals: TerminalSessions
    let live: LiveCoordinator
    let monitor: MonitorModel
    /// Conversation avec l'IA : une seule, partagée par le panneau et les menus de l'éditeur.
    let ai: AIChatModel
    /// Modèles locaux (téléchargements, choix du moteur d'IA).
    let models: LocalModelsModel
    /// Mini-lecteur (Musique, Spotify).
    let music: MusicPlayerModel
    /// Palette de commandes (⇧⌘P) et ouverture rapide (⌘P).
    let palette = PaletteModel()
    /// Git du projet ouvert (statut, branches, commit).
    let git: GitModel
    /// Serveurs de langage (erreurs soulignées, aller à la définition).
    let languageServer: LanguageServerModel
    /// Débogueur Python (points d'arrêt, pas à pas).
    let debugger: DebuggerModel
    /// Paquets Python (pip, .venv du projet).
    let packages: PackagesModel
    /// Tests pytest (onglet « Tests »).
    let tests: TestsModel
    /// Historique local des fichiers (versions gardées, restauration).
    let history: HistoryModel
    /// Notebooks Jupyter ouverts (cellules, sélection).
    let notebooks: NotebookStore
    let lessons: LessonsModel
    /// Capture stylée du code (image PNG sur un dégradé).
    let snapshot: SnapshotModel
    private var lastTreeRevision = 0

    /// Ouvre la capture stylée pour l'onglet choisi (sa sélection, sinon tout le fichier).
    func presentSnapshot() {
        guard let document = workspace.selected else { return }
        snapshot.present(document, viewState: workspace.viewState(for: document.id),
                         preset: settings.values.gradientPreset)
    }

    public init() {
        settings = AppSettings()
        layout = LayoutStore()
        workspace = WorkspaceSession()
        preview = PreviewSession()
        terminals = TerminalSessions()
        live = LiveCoordinator(settings: settings, workspace: workspace, preview: preview)
        monitor = MonitorModel(settings: settings)
        ai = AIChatModel()
        models = LocalModelsModel(settings: settings, chat: ai)
        music = MusicPlayerModel()
        git = GitModel(workspace: workspace)
        languageServer = LanguageServerModel(workspace: workspace)
        debugger = DebuggerModel(workspace: workspace)
        packages = PackagesModel(workspace: workspace)
        tests = TestsModel(workspace: workspace)
        history = HistoryModel(workspace: workspace, settings: settings)
        notebooks = NotebookStore(workspace: workspace)
        lessons = LessonsModel()
        snapshot = SnapshotModel()

        // Les paquets installés avec pip sont visibles à chaque exécution et au débogage.
        live.extraPythonPaths = { [packages] in packages.searchPaths() }
        debugger.extraPythonPaths = { [packages] in packages.searchPaths() }
        tests.extraPythonPaths = { [packages] in packages.searchPaths() }
        tests.projectFolder = { [packages] in packages.projectFolder }
        // Un noyau Python par notebook, lancé dans le dossier du fichier.
        notebooks.makeKernel = { [settings, packages] file in
            guard let python = PythonLocator.defaultInterpreter() else { return nil }
            return PythonKernel(
                interpreter: python, workingDirectory: file.deletingLastPathComponent(),
                extraPaths: packages.searchPaths(), sandboxed: settings.values.safeModeEnabled
            )
        }

        palette.commandsProvider = { [weak self] in self?.paletteCommands() ?? [] }

        // L'IA écrit son code directement dans l'onglet visé, là où l'utilisateur tape.
        ai.editor = AIChatModel.EditorBridge(
            read: { [workspace] target in
                Self.document(for: target, in: workspace)?.text
            },
            write: { [workspace, history] target, text, line in
                guard let document = Self.document(for: target, in: workspace) else { return }
                // Une copie du fichier avant que l'IA n'y écrive, pour pouvoir revenir en arrière.
                if document.text != text { history.recordBeforeAI(document.text, for: document.url) }
                workspace.select(document.id)
                workspace.updateText(text, for: document.id)
                workspace.reveal(line: line)
            }
        )

        // Aperçu → code : un clic sur un élément place le curseur sur sa ligne.
        preview.onSelectLine = { [workspace] line in workspace.reveal(line: line) }

        monitor.start()

        // Le mini-lecteur ne sonde les lecteurs que si l'app est au premier plan,
        // et se met à jour dès qu'on y revient.
        music.shouldPoll = { NSApplication.shared.isActive }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [music] _ in
            MainActor.assumeIsolated {
                guard music.isRunning else { return }
                Task { await music.refresh() }
            }
        }
        syncMusic()

        // Git suit le projet ouvert et se relit après chaque enregistrement,
        // chaque changement dans l'explorateur et chaque retour dans l'app.
        workspace.onSave = { [git, workspace, history] url in
            git.scheduleRefresh()
            if let document = workspace.documents.first(where: { $0.url == url }) {
                history.record(document.text, for: url, reason: .saved)
            }
        }
        workspace.onOpen = { [history] url, text in history.record(text, for: url, reason: .opened) }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [git] _ in
            MainActor.assumeIsolated { git.scheduleRefresh() }
        }
        syncGit()
        syncLanguageServers()
        syncConversations()

        // Rien ne se perd en quittant : les frappes pas encore enregistrées partent tout de suite.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [workspace, live, languageServer, debugger, notebooks] _ in
            MainActor.assumeIsolated {
                debugger.stop()
                notebooks.shutdownAll()
                workspace.saveAll()
                live.stopDevServer()
                live.stopWebApp()
                languageServer.shutdown()
            }
        }
    }

    /// Lance le débogueur sur l'onglet Python affiché et ouvre l'onglet « Débogage ».
    func startDebugging() {
        guard let document = workspace.selected, document.language == .python else { return }
        layout.layout.showBottomPanel = true
        layout.layout.bottomTab = .debug
        debugger.start(document, safeMode: settings.values.safeModeEnabled)
    }

    /// Lance pytest (tout le projet ou le fichier actif) et ouvre l'onglet « Tests ».
    func runTests(currentFile: Bool = false) {
        layout.layout.showBottomPanel = true
        layout.layout.bottomTab = .tests
        let safeMode = settings.values.safeModeEnabled
        if currentFile { tests.runCurrentFile(safeMode: safeMode) } else { tests.runAll(safeMode: safeMode) }
    }

    /// Onglet visé par une modification de l'IA : celui d'origine, sinon un onglet du même nom.
    private static func document(for target: AIChatModel.EditTarget, in workspace: WorkspaceSession) -> EditorDocument? {
        if let id = target.documentID, let document = workspace.documents.first(where: { $0.id == id }) {
            return document
        }
        return workspace.documents.first { $0.name == target.fileName }
    }

    /// Donne à Git le dossier à suivre, puis recommence à chaque changement.
    private func syncGit() {
        let (anchor, revision) = withObservationTracking {
            (workspace.projectRoot ?? workspace.selected?.url.deletingLastPathComponent(), workspace.tree.revision)
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncGit() }
        }
        git.setAnchor(anchor)
        if revision != lastTreeRevision {
            lastTreeRevision = revision
            git.scheduleRefresh()
        }
    }

    /// Range les conversations IA dans le dossier du projet ouvert, à chaque changement de projet.
    private func syncConversations() {
        let root = withObservationTracking {
            workspace.projectRoot
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncConversations() }
        }
        ai.attach(ConversationStore(directory: ConversationStore.directory(for: root)))
    }

    /// Tient les serveurs de langage à jour d'après les onglets et le réglage, à chaque changement.
    private func syncLanguageServers() {
        let (enabled, ruffEnabled) = withObservationTracking {
            _ = workspace.documents
            _ = workspace.projectRoot
            return (settings.values.editorLanguageServer, settings.values.editorRuff)
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncLanguageServers() }
        }
        languageServer.ruffEnabled = ruffEnabled
        if languageServer.isEnabled != enabled {
            languageServer.isEnabled = enabled // relance sync()
        } else {
            languageServer.sync()
        }
    }

    /// Applique les réglages Musique au mini-lecteur, puis recommence à chaque changement.
    private func syncMusic() {
        let values = withObservationTracking {
            settings.values
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncMusic() }
        }
        let source = MusicSource(rawValue: values.musicSource)
        // N'écrire que ce qui change : chaque écriture relance un rafraîchissement.
        if music.preferredSource != source { music.preferredSource = source }
        if music.loadsArtwork != values.musicShowArtwork { music.loadsArtwork = values.musicShowArtwork }
        if values.musicEnabled { music.start() } else { music.stop() }
    }
}

public extension View {
    /// Injecte tout l'état de l'app dans l'environnement SwiftUI.
    func environment(_ model: AppModel) -> some View {
        self
            .environment(model.settings)
            .environment(model.layout)
            .environment(model.workspace)
            .environment(model.preview)
            .environment(model.terminals)
            .environment(model.live)
            .environment(model.monitor)
            .environment(model.ai)
            .environment(model.models)
            .environment(model.music)
            .environment(model.palette)
            .environment(model.git)
            .environment(model.languageServer)
            .environment(model.debugger)
            .environment(model.packages)
            .environment(model.tests)
            .environment(model.history)
            .environment(model.notebooks)
            .environment(model.lessons)
            .environment(model.snapshot)
            .environment(\.glassEnabled, model.settings.values.glassEnabled)
    }
}
