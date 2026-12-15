public import Foundation
public import Observation
public import LivePreview
import Core

/// Langage d'un document, déduit de son extension.
public enum DocumentLanguage: String, Sendable {
    case python, html, notebook, other

    init(fileName: String) {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "py", "pyw": self = .python
        case "html", "htm": self = .html
        case "ipynb": self = .notebook
        default: self = .other
        }
    }

    var systemImage: String {
        switch self {
        case .python: "chevron.left.forwardslash.chevron.right"
        case .html: "globe"
        case .notebook: "book.pages"
        case .other: "doc.text"
        }
    }
}

/// Document ouvert dans l'éditeur (un onglet), lié à un fichier sur le disque.
public struct EditorDocument: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var url: URL
    public var text: String
    public var name: String { url.lastPathComponent }
    public var language: DocumentLanguage { DocumentLanguage(fileName: name) }
}

/// Position d'un fichier dans l'éditeur : sélection (UTF-16), ligne du curseur et défilement.
/// Gardée pour chaque fichier et restaurée quand on y revient, même après une relance.
public struct EditorViewState: Codable, Equatable, Sendable {
    public var selectionLocation: Int
    public var selectionLength: Int
    /// Ligne du curseur (1 = première ligne).
    public var line: Int
    /// Haut de la zone visible, en points.
    public var scrollY: Double
    /// Dernière utilisation : les plus anciennes sont oubliées au-delà de `WorkspaceSession.viewStateLimit`.
    public var used: Date

    public init(selectionLocation: Int, selectionLength: Int = 0, line: Int, scrollY: Double, used: Date = .now) {
        self.selectionLocation = selectionLocation
        self.selectionLength = selectionLength
        self.line = line
        self.scrollY = scrollY
        self.used = used
    }
}

/// Projet ouvert, onglets, document actif, curseur et demandes de navigation.
///
/// Sans projet, deux brouillons (`index.html`, `main.py`) vivent dans Application Support.
/// Chaque document est enregistré automatiquement 0,8 s après la dernière frappe ;
/// ⌘S enregistre tout de suite. La session (projet, onglets, onglet actif, curseur et
/// défilement de chaque fichier) est restaurée au lancement suivant.
@MainActor
@Observable
public final class WorkspaceSession {
    /// Dossier du projet ouvert dans l'explorateur.
    public private(set) var projectRoot: URL?
    /// Projets ouverts récemment (le plus récent d'abord).
    public private(set) var recentProjects: [URL]
    public private(set) var documents: [EditorDocument] = []
    public private(set) var selectedID: EditorDocument.ID?
    /// Document du second volet de l'éditeur, à droite (nil : éditeur non scindé).
    public private(set) var splitID: EditorDocument.ID?
    /// Ligne du curseur (1 = première ligne).
    public var cursorLine = 1
    /// Demande « afficher cette ligne dans l'éditeur » (aperçu → code, problèmes…).
    public private(set) var revealRequest: LineHighlightRequest?
    /// Arborescence affichée dans l'explorateur.
    let tree = ProjectTree()
    /// Dernière erreur à montrer à l'utilisateur (fichier illisible, nom déjà pris…).
    public var errorMessage: String?
    /// Dossier des brouillons.
    public let scratchDirectory: URL

    @ObservationIgnored private var saveTasks: [EditorDocument.ID: Task<Void, Never>] = [:]
    /// Appelé après chaque enregistrement sur le disque (Git se met à jour).
    @ObservationIgnored var onSave: ((URL) -> Void)?
    /// Appelé après l'ouverture d'un fichier dans un nouvel onglet (URL, texte lu).
    @ObservationIgnored var onOpen: ((URL, String) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    /// Curseur et défilement par chemin de fichier. Hors observation : change à chaque défilement.
    @ObservationIgnored private var viewStates: [String: EditorViewState]
    /// Nombre de fichiers dont la position est gardée.
    static let viewStateLimit = 200

    private enum Key {
        static let projectRoot = "BetterCoding.projectRoot"
        static let recentProjects = "BetterCoding.recentProjects"
        static let openFiles = "BetterCoding.openFiles"
        static let selectedFile = "BetterCoding.selectedFile"
        static let viewStates = "BetterCoding.editorViewStates"
    }

    public init(scratchDirectory: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let scratch = scratchDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding/Scratch", directoryHint: .isDirectory)
        self.scratchDirectory = scratch
        viewStates = defaults.data(forKey: Key.viewStates)
            .flatMap { try? JSONDecoder().decode([String: EditorViewState].self, from: $0) } ?? [:]
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)

        recentProjects = (defaults.stringArray(forKey: Key.recentProjects) ?? [])
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }

        if let path = defaults.string(forKey: Key.projectRoot), FileManager.default.fileExists(atPath: path) {
            projectRoot = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
        }

        // Restauration des onglets ; au tout premier lancement, les deux brouillons.
        let savedPaths = defaults.stringArray(forKey: Key.openFiles)
        let paths = savedPaths ?? Self.scratchSamples(in: scratch)
        for path in paths {
            let url = URL(filePath: path)
            if let text = try? ProjectFiles.readText(at: url) {
                documents.append(EditorDocument(id: UUID(), url: url.standardizedFileURL, text: text))
            }
        }
        let lastPath = defaults.string(forKey: Key.selectedFile)
        selectedID = documents.first { $0.url.path == lastPath }?.id ?? documents.first?.id
        cursorLine = selected.flatMap { viewStates[$0.url.path]?.line } ?? 1
    }

    /// Crée au besoin les brouillons d'exemple et renvoie leurs chemins.
    private static func scratchSamples(in directory: URL) -> [String] {
        [("index.html", SampleCode.html), ("main.py", SampleCode.python)].map { name, sample in
            let url = directory.appending(path: name)
            if !FileManager.default.fileExists(atPath: url.path) {
                try? sample.write(to: url, atomically: true, encoding: .utf8)
            }
            return url.path
        }
    }

    // MARK: Document actif

    public var selected: EditorDocument? {
        guard let selectedID else { return nil }
        return documents.first { $0.id == selectedID }
    }

    /// Dossier du document actif : URL de base de l'aperçu web et dossier de travail de Python.
    public var directory: URL {
        selected?.url.deletingLastPathComponent() ?? scratchDirectory
    }

    public func select(_ id: EditorDocument.ID) {
        guard id != selectedID, documents.contains(where: { $0.id == id }) else { return }
        selectedID = id
        cursorLine = selected.flatMap { viewStates[$0.url.path]?.line } ?? 1
        persistSession()
    }

    // MARK: Éditeur scindé

    /// Document affiché dans le second volet (les notebooks n'y vont pas : ils ont leur propre vue).
    public var splitDocument: EditorDocument? {
        guard let splitID else { return nil }
        return documents.first { $0.id == splitID }
    }

    /// Documents qui peuvent aller dans le second volet.
    public var splittableDocuments: [EditorDocument] {
        documents.filter { $0.language != .notebook }
    }

    /// Ouvre le second volet avec le document actif (ou le premier possible), ou le ferme.
    public func toggleSplit() {
        if splitID != nil {
            splitID = nil
        } else if let selected, selected.language != .notebook {
            splitID = selected.id
        } else {
            splitID = splittableDocuments.first?.id
        }
    }

    /// Affiche un document ouvert dans le second volet.
    public func showInSplit(_ id: EditorDocument.ID) {
        guard splittableDocuments.contains(where: { $0.id == id }) else { return }
        splitID = id
    }

    public func closeSplit() { splitID = nil }

    // MARK: Onglets

    /// Ouvre un fichier dans un onglet (ou active son onglet s'il est déjà ouvert).
    /// Renvoie `false` si le fichier n'est pas du texte éditable.
    @discardableResult
    public func open(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        if let existing = documents.first(where: { $0.url == url }) {
            select(existing.id)
            return true
        }
        do {
            let text = try ProjectFiles.readText(at: url)
            let document = EditorDocument(id: UUID(), url: url, text: text)
            // Le nouvel onglet se place juste après l'onglet actif.
            let index = selectedID.flatMap { id in documents.firstIndex { $0.id == id } }.map { $0 + 1 } ?? documents.endIndex
            documents.insert(document, at: index)
            select(document.id)
            onOpen?(url, text)
            return true
        } catch ProjectFiles.FileError.tooLarge {
            errorMessage = L("error.file.tooLarge \(url.lastPathComponent)")
        } catch ProjectFiles.FileError.notText {
            errorMessage = L("error.file.notText \(url.lastPathComponent)")
        } catch {
            errorMessage = L("error.file.read \(url.lastPathComponent)") + "\n" + error.localizedDescription
        }
        return false
    }

    /// Ferme un onglet (après avoir enregistré ses dernières modifications).
    public func close(_ id: EditorDocument.ID) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        flushSave(of: id)
        documents.remove(at: index)
        if splitID == id { splitID = nil }
        if selectedID == id {
            let next = documents.indices.contains(index) ? documents[index] : documents.last
            selectedID = next?.id
            cursorLine = next.flatMap { viewStates[$0.url.path]?.line } ?? 1
        }
        persistSession()
    }

    /// Ferme tous les onglets sauf celui donné.
    public func closeOthers(than id: EditorDocument.ID) {
        for document in documents where document.id != id { close(document.id) }
    }

    // MARK: Projet

    /// Ouvre un dossier dans l'explorateur.
    public func openProject(_ url: URL) {
        let url = url.standardizedFileURL
        projectRoot = url
        recentProjects = Array(([url] + recentProjects.filter { $0 != url }).prefix(8))
        defaults.set(url.path, forKey: Key.projectRoot)
        defaults.set(recentProjects.map(\.path), forKey: Key.recentProjects)
        tree.reset()
    }

    /// Ferme le projet : ses onglets sont fermés, les autres restent.
    public func closeProject() {
        guard let root = projectRoot else { return }
        for document in documents where ProjectFiles.isInside(document.url, root) { close(document.id) }
        projectRoot = nil
        defaults.removeObject(forKey: Key.projectRoot)
    }

    public func forgetRecentProjects() {
        recentProjects = []
        defaults.removeObject(forKey: Key.recentProjects)
    }

    /// Relit l'arborescence (après une modification faite hors de l'app).
    public func reloadTree() { tree.reload() }

    // MARK: Fichiers

    /// Crée un fichier (ouvert aussitôt) ou un dossier.
    @discardableResult
    public func createItem(named name: String, in directory: URL, isDirectory: Bool) -> URL? {
        do {
            let url = try ProjectFiles.create(name: name, in: directory, isDirectory: isDirectory)
            tree.reload()
            if !isDirectory { open(url) }
            return url
        } catch {
            errorMessage = describe(error)
            return nil
        }
    }

    /// Renomme un fichier ou un dossier ; les onglets concernés suivent.
    public func rename(_ url: URL, to name: String) {
        do {
            // Les enregistrements en attente doivent partir avant le déplacement.
            for document in documents where ProjectFiles.isInside(document.url, url) { flushSave(of: document.id) }
            let target = try ProjectFiles.rename(url, to: name)
            let oldPath = url.standardizedFileURL.path
            for index in documents.indices where ProjectFiles.isInside(documents[index].url, url) {
                let suffix = documents[index].url.path.dropFirst(oldPath.count)
                documents[index].url = URL(filePath: target.path + suffix).standardizedFileURL
            }
            // Les positions gardées suivent aussi (fichiers fermés compris).
            for path in Array(viewStates.keys) where path == oldPath || path.hasPrefix(oldPath + "/") {
                let newPath = URL(filePath: target.path + path.dropFirst(oldPath.count)).standardizedFileURL.path
                viewStates[newPath] = viewStates.removeValue(forKey: path)
            }
            tree.reload()
            persistSession()
        } catch {
            errorMessage = describe(error)
        }
    }

    /// Met un fichier ou un dossier à la corbeille ; ses onglets sont fermés.
    public func moveToTrash(_ url: URL) {
        for document in documents where ProjectFiles.isInside(document.url, url) {
            saveTasks[document.id]?.cancel()
            saveTasks[document.id] = nil
            close(document.id)
        }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            errorMessage = describe(error)
        }
        tree.reload()
    }

    private func describe(_ error: any Error) -> String {
        switch error {
        case ProjectFiles.FileError.invalidName: L("error.file.invalidName")
        case ProjectFiles.FileError.alreadyExists(let name): L("error.file.exists \(name)")
        default: error.localizedDescription
        }
    }

    // MARK: Texte et enregistrement

    /// Met à jour le texte d'un document et planifie son enregistrement (0,8 s après la dernière frappe).
    public func updateText(_ text: String, for id: EditorDocument.ID) {
        guard let index = documents.firstIndex(where: { $0.id == id }), documents[index].text != text else { return }
        documents[index].text = text
        saveTasks[id]?.cancel()
        saveTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.write(id)
        }
    }

    /// Enregistre tout de suite les documents modifiés (⌘S, fermeture de l'app).
    public func saveAll() {
        for id in Array(saveTasks.keys) { flushSave(of: id) }
        persistViewStates()
    }

    private func flushSave(of id: EditorDocument.ID) {
        guard let task = saveTasks[id] else { return }
        task.cancel()
        write(id)
    }

    private func write(_ id: EditorDocument.ID) {
        saveTasks[id] = nil
        // L'URL est relue au moment d'écrire : un renommage entre-temps est pris en compte.
        guard let document = documents.first(where: { $0.id == id }) else { return }
        do {
            try document.text.write(to: document.url, atomically: true, encoding: .utf8)
            onSave?(document.url)
        } catch {
            Log.app.error("Enregistrement impossible : \(error.localizedDescription)")
            errorMessage = L("error.file.write \(document.name)") + "\n" + error.localizedDescription
        }
    }

    private func persistSession() {
        defaults.set(documents.map(\.url.path), forKey: Key.openFiles)
        defaults.set(selected?.url.path, forKey: Key.selectedFile)
        persistViewStates()
    }

    // MARK: Curseur et défilement par fichier

    /// Dernière position connue d'un document (nil = jamais ouvert, ou oublié).
    public func viewState(for id: EditorDocument.ID) -> EditorViewState? {
        documents.first { $0.id == id }.flatMap { viewStates[$0.url.path] }
    }

    /// Retient la position d'un document (appelé par l'éditeur à chaque déplacement ou défilement).
    /// Écrite sur le disque au prochain changement d'onglet, ⌘S ou à la fermeture de l'app.
    public func rememberViewState(_ state: EditorViewState, for id: EditorDocument.ID) {
        guard let document = documents.first(where: { $0.id == id }) else { return }
        viewStates[document.url.path] = state
    }

    private func persistViewStates() {
        if viewStates.count > Self.viewStateLimit {
            let kept = viewStates.sorted { $0.value.used > $1.value.used }.prefix(Self.viewStateLimit)
            viewStates = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        if let data = try? JSONEncoder().encode(viewStates) {
            defaults.set(data, forKey: Key.viewStates)
        }
    }

    /// Relit sur le disque les onglets changés par un autre programme (Git : annuler,
    /// changer de branche). Les onglets avec des frappes pas encore enregistrées sont gardés.
    public func reloadDocumentsFromDisk() {
        for index in documents.indices where saveTasks[documents[index].id] == nil {
            guard let text = try? String(contentsOf: documents[index].url, encoding: .utf8),
                  text != documents[index].text else { continue }
            documents[index].text = text
        }
    }

    /// Place le curseur sur une ligne et la fait clignoter dans l'éditeur.
    public func reveal(line: Int) {
        revealRequest = LineHighlightRequest(line: line)
    }
}
