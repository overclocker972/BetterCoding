import Foundation
import Observation
import LanguageServer
import Execution
import Core

/// Serveurs de langage (LSP) des onglets ouverts : erreurs soulignées et « aller à la définition ».
///
/// Un serveur par (langage, dossier racine) : le projet ouvert, sinon le dossier du fichier.
/// Les onglets sont suivis automatiquement : ouverture, frappes (regroupées), fermeture.
/// Sans serveur installé pour un langage, rien ne se passe pour ce langage.
@Observable
@MainActor
final class LanguageServerModel {
    /// Diagnostics par fichier (chemin canonique).
    private(set) var diagnosticsByPath: [String: [LSPDiagnostic]] = [:]
    /// Problèmes trouvés par ruff dans les fichiers Python (chemin canonique).
    private(set) var ruffDiagnosticsByPath: [String: [LSPDiagnostic]] = [:]
    /// Noms des serveurs qui tournent (ex. « jedi », « sourcekit-lsp »).
    private(set) var runningServers: [String] = []

    /// Désactivé dans les réglages : tous les serveurs s'arrêtent.
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { stopAll() }
            sync()
        }
    }

    /// Vérification des fichiers Python par ruff (réglage à part du serveur de langage).
    var ruffEnabled = true {
        didSet {
            guard ruffEnabled != oldValue else { return }
            syncRuff()
        }
    }

    private struct ClientKey: Hashable {
        var commandID: String
        var root: String
    }

    private struct OpenDocument {
        var key: ClientKey
        var url: URL
        var text: String
    }

    @ObservationIgnored private let workspace: WorkspaceSession
    @ObservationIgnored private var catalogCache: LanguageServerCatalog?
    @ObservationIgnored private var commandCache: [String: LanguageServerCommand?] = [:]
    @ObservationIgnored private var clients: [ClientKey: LanguageServerClient] = [:]
    /// Serveurs qui n'ont pas démarré : on ne réessaie pas à chaque frappe.
    @ObservationIgnored private var failed: Set<ClientKey> = []
    @ObservationIgnored private var opened: [String: OpenDocument] = [:]
    @ObservationIgnored private var changeTasks: [String: Task<Void, Never>] = [:]
    /// ruff : nil tant qu'il n'a pas été cherché, .some(nil) s'il est introuvable.
    @ObservationIgnored private var ruffCache: RuffTool??
    /// Texte déjà vérifié (ou en cours) par fichier, pour ne relancer ruff qu'après un changement.
    @ObservationIgnored private var ruffChecked: [String: String] = [:]
    @ObservationIgnored private var ruffTasks: [String: Task<Void, Never>] = [:]

    init(workspace: WorkspaceSession) {
        self.workspace = workspace
    }

    // MARK: Diagnostics

    static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    func diagnostics(for url: URL) -> [LSPDiagnostic] {
        let path = Self.canonicalPath(url)
        return (diagnosticsByPath[path] ?? []) + (ruffDiagnosticsByPath[path] ?? [])
    }

    /// Nombre d'erreurs et d'avertissements, tous fichiers ouverts confondus.
    var problemCounts: (errors: Int, warnings: Int) {
        var errors = 0, warnings = 0
        for list in Array(diagnosticsByPath.values) + Array(ruffDiagnosticsByPath.values) {
            for diagnostic in list {
                if diagnostic.severity == .error { errors += 1 } else if diagnostic.severity == .warning { warnings += 1 }
            }
        }
        return (errors, warnings)
    }

    // MARK: Suivi des onglets

    /// Met les serveurs à jour d'après les onglets ouverts. Appelé à chaque changement.
    func sync() {
        var wanted: [String: (document: EditorDocument, command: LanguageServerCommand, languageID: String)] = [:]
        if isEnabled {
            for document in workspace.documents {
                guard let languageID = LanguageServerCatalog.languageID(forExtension: document.url.pathExtension),
                      let command = command(forLanguage: languageID) else { continue }
                wanted[Self.canonicalPath(document.url)] = (document, command, languageID)
            }
        }

        // Onglets fermés.
        for (path, open) in opened where wanted[path] == nil {
            changeTasks.removeValue(forKey: path)?.cancel()
            clients[open.key]?.close(open.url)
            opened.removeValue(forKey: path)
            diagnosticsByPath.removeValue(forKey: path)
        }

        for (path, entry) in wanted {
            let url = entry.document.url
            if var open = opened[path] {
                guard open.text != entry.document.text else { continue }
                open.text = entry.document.text
                opened[path] = open
                scheduleChange(path: path)
                continue
            }
            let key = ClientKey(commandID: entry.command.id, root: root(for: url).path)
            guard !failed.contains(key), let client = client(for: key, command: entry.command) else { continue }
            opened[path] = OpenDocument(key: key, url: url, text: entry.document.text)
            client.open(url, languageID: entry.languageID, text: entry.document.text)
        }

        // Serveurs devenus inutiles.
        let used = Set(opened.values.map(\.key))
        for (key, client) in clients where !used.contains(key) {
            client.stop()
            clients.removeValue(forKey: key)
        }
        updateRunning()
        syncRuff()
    }

    /// Les frappes sont regroupées : le texte part 250 ms après la dernière.
    private func scheduleChange(path: String) {
        changeTasks[path]?.cancel()
        changeTasks[path] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, let open = self.opened[path] else { return }
            self.changeTasks[path] = nil
            self.clients[open.key]?.change(open.url, text: open.text)
        }
    }

    /// Envoie tout de suite les frappes en attente pour ce fichier.
    private func flushChange(path: String) {
        guard let task = changeTasks.removeValue(forKey: path) else { return }
        task.cancel()
        if let open = opened[path] { clients[open.key]?.change(open.url, text: open.text) }
    }

    private func root(for url: URL) -> URL {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        if let project = workspace.projectRoot?.standardizedFileURL {
            let projectPath = project.path.hasSuffix("/") ? project.path : project.path + "/"
            if folder.path == project.path || folder.path.hasPrefix(projectPath) { return project }
        }
        return folder
    }

    private func command(forLanguage languageID: String) -> LanguageServerCommand? {
        if let cached = commandCache[languageID] { return cached }
        if catalogCache == nil {
            catalogCache = LanguageServerCatalog(python: PythonLocator.defaultInterpreter())
        }
        let command = catalogCache?.command(forLanguage: languageID)
        commandCache[languageID] = command
        return command
    }

    private func client(for key: ClientKey, command: LanguageServerCommand) -> LanguageServerClient? {
        if let existing = clients[key] { return existing }
        let client = LanguageServerClient(
            command: command,
            root: URL(fileURLWithPath: key.root, isDirectory: true),
            onDiagnostics: { [weak self] url, diagnostics in
                Task { @MainActor in self?.receive(diagnostics, for: url) }
            },
            onExit: { [weak self] in
                Task { @MainActor in self?.serverExited(key) }
            }
        )
        clients[key] = client
        Task { @MainActor [weak self] in
            let started = await client.start()
            guard !started, let self else { return }
            self.serverExited(key)
        }
        return client
    }

    private func receive(_ diagnostics: [LSPDiagnostic], for url: URL) {
        let path = Self.canonicalPath(url)
        // Un fichier fermé entre-temps ne garde pas ses erreurs.
        guard opened[path] != nil else { return }
        if diagnostics.isEmpty {
            diagnosticsByPath.removeValue(forKey: path)
        } else if diagnosticsByPath[path] != diagnostics {
            diagnosticsByPath[path] = diagnostics
        }
    }

    /// Serveur arrêté tout seul (ou jamais démarré) : ses fichiers perdent leurs erreurs,
    /// et ce serveur n'est plus relancé pendant la session.
    private func serverExited(_ key: ClientKey) {
        guard let client = clients[key] else { return }
        client.stop()
        clients.removeValue(forKey: key)
        failed.insert(key)
        for (path, open) in opened where open.key == key {
            opened.removeValue(forKey: path)
            diagnosticsByPath.removeValue(forKey: path)
        }
        updateRunning()
    }

    private func stopAll() {
        for task in changeTasks.values { task.cancel() }
        changeTasks = [:]
        for client in clients.values { client.stop() }
        clients = [:]
        opened = [:]
        failed = []
        diagnosticsByPath = [:]
        updateRunning()
    }

    /// À la fermeture de l'app.
    func shutdown() {
        for client in clients.values { client.stop() }
        clients = [:]
        for task in ruffTasks.values { task.cancel() }
        ruffTasks = [:]
    }

    private func updateRunning() {
        let names = Set(clients.keys.map(\.commandID)).sorted()
        if names != runningServers { runningServers = names }
    }

    // MARK: ruff

    private var ruffTool: RuffTool? {
        if let cached = ruffCache { return cached }
        let tool = RuffTool.locate(python: PythonLocator.defaultInterpreter())
        ruffCache = .some(tool)
        return tool
    }

    /// Vrai si ruff peut mettre en forme ce fichier (Python, ruff trouvé).
    func canUseRuff(_ url: URL) -> Bool {
        Self.isPython(url) && ruffTool != nil
    }

    private static func isPython(_ url: URL) -> Bool {
        ["py", "pyi"].contains(url.pathExtension.lowercased())
    }

    /// Lance ruff sur les fichiers Python ouverts dont le texte a changé (400 ms après la dernière frappe).
    private func syncRuff() {
        var wanted: [String: EditorDocument] = [:]
        if ruffEnabled {
            for document in workspace.documents where Self.isPython(document.url) {
                wanted[Self.canonicalPath(document.url)] = document
            }
        }
        for path in Set(ruffChecked.keys).union(ruffDiagnosticsByPath.keys) where wanted[path] == nil {
            ruffTasks.removeValue(forKey: path)?.cancel()
            ruffChecked.removeValue(forKey: path)
            ruffDiagnosticsByPath.removeValue(forKey: path)
        }
        guard !wanted.isEmpty, let ruff = ruffTool else { return }
        for (path, document) in wanted where ruffChecked[path] != document.text {
            let text = document.text, url = document.url
            let first = ruffChecked[path] == nil
            ruffChecked[path] = text
            ruffTasks[path]?.cancel()
            ruffTasks[path] = Task { @MainActor [weak self] in
                if !first { try? await Task.sleep(for: .milliseconds(400)) }
                guard !Task.isCancelled else { return }
                let found = await ruff.check(text, fileURL: url)
                guard !Task.isCancelled, let self, self.ruffChecked[path] == text else { return }
                self.ruffTasks[path] = nil
                guard let found else { return }
                if found.isEmpty {
                    self.ruffDiagnosticsByPath.removeValue(forKey: path)
                } else if self.ruffDiagnosticsByPath[path] != found {
                    self.ruffDiagnosticsByPath[path] = found
                }
            }
        }
    }

    /// Texte mis en forme (`ruff format`) ou corrigé (`ruff check --fix`), nil si impossible.
    func ruff(_ action: RuffTool.Action, url: URL, text: String) async -> String? {
        guard Self.isPython(url), let ruff = ruffTool else { return nil }
        return await ruff.transform(text, fileURL: url, action: action)
    }

    // MARK: Aller à la définition

    /// Ouvre la définition du symbole à cette position (ligne et colonne UTF-16, à partir de 0).
    /// Renvoie faux si aucun serveur ne connaît ce symbole.
    @discardableResult
    func goToDefinition(url: URL, line: Int, character: Int) async -> Bool {
        let path = Self.canonicalPath(url)
        guard let open = opened[path], let client = clients[open.key] else { return false }
        flushChange(path: path)
        let locations = await client.definition(of: open.url, at: LSPPosition(line: line, character: character))
        guard let target = locations.first else { return false }
        guard workspace.open(target.url) else { return false }
        workspace.reveal(line: target.range.start.line + 1)
        return true
    }

    /// Aide du symbole sous la souris (type, documentation), nil si rien.
    func hover(url: URL, line: Int, character: Int) async -> String? {
        let path = Self.canonicalPath(url)
        guard let open = opened[path], let client = clients[open.key] else { return nil }
        flushChange(path: path)
        return await client.hover(of: open.url, at: LSPPosition(line: line, character: character))
    }

    /// Renomme le symbole partout dans le projet. Les onglets ouverts sont modifiés comme
    /// une frappe (⌘Z possible) ; les autres fichiers sont réécrits sur le disque.
    /// Renvoie le nombre de fichiers changés (0 : rien à renommer ou serveur muet).
    func rename(url: URL, line: Int, character: Int, newName: String) async -> Int {
        let path = Self.canonicalPath(url)
        guard let open = opened[path], let client = clients[open.key] else { return 0 }
        flushChange(path: path)
        guard let edit = await client.rename(of: open.url, at: LSPPosition(line: line, character: character),
                                             newName: newName) else { return 0 }
        var changed = 0
        for (fileURL, edits) in edit.changes {
            let filePath = Self.canonicalPath(fileURL)
            if let document = workspace.documents.first(where: { Self.canonicalPath($0.url) == filePath }) {
                let text = LSPTextEdit.apply(edits, to: document.text)
                guard text != document.text else { continue }
                workspace.updateText(text, for: document.id)
                changed += 1
            } else if let original = try? String(contentsOf: fileURL, encoding: .utf8) {
                let text = LSPTextEdit.apply(edits, to: original)
                guard text != original else { continue }
                do {
                    try text.write(to: fileURL, atomically: true, encoding: .utf8)
                    changed += 1
                } catch {
                    Log.app.error("Renommage : écriture impossible de \(fileURL.path) : \(error.localizedDescription)")
                }
            }
        }
        return changed
    }

    /// Vrai si un serveur suit ce fichier (le menu « Aller à la définition » est alors proposé).
    func handles(_ url: URL) -> Bool {
        opened[Self.canonicalPath(url)] != nil
    }
}
