import Foundation
import Observation
import Core

/// Les notebooks ouverts : un `NotebookEditor` par onglet `.ipynb`.
///
/// L'éditeur survit au changement d'onglet (cellule choisie, markdown en cours d'édition…).
@MainActor
@Observable
final class NotebookStore {
    @ObservationIgnored private var editors: [UUID: NotebookEditor] = [:]
    @ObservationIgnored private weak var workspace: WorkspaceSession?

    init(workspace: WorkspaceSession) {
        self.workspace = workspace
    }

    /// L'éditeur d'un document (créé au premier affichage).
    func editor(for id: EditorDocument.ID) -> NotebookEditor {
        if let editor = editors[id] { return editor }
        let editor = NotebookEditor(documentID: id) { [weak workspace] text in
            workspace?.updateText(text, for: id)
        }
        editors[id] = editor
        prune()
        return editor
    }

    /// Oublie les éditeurs des onglets fermés.
    private func prune() {
        guard let workspace else { return }
        let open = Set(workspace.documents.map(\.id))
        for id in editors.keys where !open.contains(id) {
            editors[id]?.flush()
            editors[id] = nil
        }
    }
}

/// L'état d'un notebook ouvert : cellules analysées depuis le texte du fichier.
///
/// Le texte `.ipynb` de l'onglet reste la seule vérité : chaque modification réécrit
/// le JSON (après une courte pause pendant la frappe), et un texte changé ailleurs
/// (IA, vue JSON, fichier rechargé) est réanalysé.
@MainActor
@Observable
final class NotebookEditor {
    let documentID: UUID
    private(set) var notebook: Notebook?
    private(set) var parseError: Notebook.ParseError?
    /// Vrai : l'onglet montre le JSON brut dans l'éditeur de code.
    var showsRawText = false
    var selectedCellID: NotebookCell.ID?
    /// Cellules markdown ouvertes en édition (les autres sont affichées mises en forme).
    var editingMarkdown: Set<NotebookCell.ID> = []
    /// Cellule dont l'éditeur doit prendre le focus (remis à nil une fois fait).
    var focusRequest: NotebookCell.ID?

    @ObservationIgnored private let write: @MainActor (String) -> Void
    @ObservationIgnored private var lastText: String?
    @ObservationIgnored private var writeTask: Task<Void, Never>?

    init(documentID: UUID, write: @escaping @MainActor (String) -> Void) {
        self.documentID = documentID
        self.write = write
    }

    /// Relit le texte du fichier s'il a changé depuis notre dernière écriture.
    func sync(text: String) {
        guard text != lastText else { return }
        writeTask?.cancel()
        writeTask = nil
        lastText = text
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Nouveau fichier vide : il devient un notebook valide d'une cellule.
            notebook = .empty()
            parseError = nil
            scheduleWrite(after: .zero)
            return
        }
        do {
            notebook = try Notebook(json: text)
            parseError = nil
            if let selectedCellID, notebook?.index(of: selectedCellID) == nil { self.selectedCellID = nil }
        } catch {
            notebook = nil
            parseError = error
        }
    }

    /// Modifie le notebook puis réécrit le fichier (`typing` : attend une pause de frappe).
    func update(typing: Bool = false, _ change: (inout Notebook) -> Void) {
        guard var notebook else { return }
        change(&notebook)
        self.notebook = notebook
        scheduleWrite(after: typing ? .milliseconds(300) : .zero)
    }

    /// Écrit tout de suite une modification en attente.
    func flush() {
        guard writeTask != nil else { return }
        writeTask?.cancel()
        writeTask = nil
        writeNow()
    }

    private func scheduleWrite(after delay: Duration) {
        writeTask?.cancel()
        writeTask = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            self?.writeTask = nil
            self?.writeNow()
        }
    }

    private func writeNow() {
        guard let notebook else { return }
        let text = notebook.jsonText()
        lastText = text
        write(text)
    }

    // MARK: - Cellules

    func setSource(_ source: String, of id: NotebookCell.ID) {
        update(typing: true) { notebook in
            guard let index = notebook.index(of: id), notebook.cells[index].source != source else { return }
            notebook.cells[index].source = source
        }
    }

    /// Ajoute une cellule après `id` (ou à la fin) et la sélectionne.
    func insertCell(_ kind: NotebookCell.Kind, after id: NotebookCell.ID?) {
        let cell = NotebookCell(kind: kind)
        update { notebook in
            if let id, let index = notebook.index(of: id) {
                notebook.cells.insert(cell, at: index + 1)
            } else {
                notebook.cells.append(cell)
            }
        }
        select(cell.id)
        if kind == .markdown { editingMarkdown.insert(cell.id) }
        focusRequest = cell.id
    }

    /// Choisit une cellule ; les autres cellules markdown repassent en mise en forme.
    func select(_ id: NotebookCell.ID) {
        guard selectedCellID != id else { return }
        selectedCellID = id
        editingMarkdown = editingMarkdown.filter { $0 == id }
    }

    /// Ouvre une cellule markdown en édition (double-clic).
    func editMarkdown(_ id: NotebookCell.ID) {
        select(id)
        editingMarkdown.insert(id)
        focusRequest = id
    }

    /// Échap : la cellule markdown repasse en mise en forme.
    func finishMarkdown(_ id: NotebookCell.ID) {
        editingMarkdown.remove(id)
    }

    /// ⇧↩ : passe à la cellule suivante (ou en crée une de code à la fin).
    func advance(from id: NotebookCell.ID) {
        flush()
        editingMarkdown.remove(id)
        guard let notebook, let index = notebook.index(of: id) else { return }
        if index + 1 < notebook.cells.count {
            let next = notebook.cells[index + 1]
            select(next.id)
            if next.kind != .markdown { focusRequest = next.id }
        } else {
            insertCell(.code, after: id)
        }
    }

    func deleteCell(_ id: NotebookCell.ID) {
        guard let notebook, let index = notebook.index(of: id) else { return }
        update { $0.cells.remove(at: index) }
        editingMarkdown.remove(id)
        if selectedCellID == id {
            let remaining = self.notebook?.cells ?? []
            selectedCellID = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
        }
    }

    /// Déplace une cellule vers le haut (`-1`) ou le bas (`+1`).
    func moveCell(_ id: NotebookCell.ID, by offset: Int) {
        guard let notebook, let index = notebook.index(of: id) else { return }
        let target = index + offset
        guard notebook.cells.indices.contains(target) else { return }
        update { $0.cells.swapAt(index, target) }
    }

    func canMove(_ id: NotebookCell.ID, by offset: Int) -> Bool {
        guard let notebook, let index = notebook.index(of: id) else { return false }
        return notebook.cells.indices.contains(index + offset)
    }

    /// Change le type d'une cellule (code ↔ markdown ↔ brut) ; les sorties partent.
    func setKind(_ kind: NotebookCell.Kind, of id: NotebookCell.ID) {
        update { notebook in
            guard let index = notebook.index(of: id), notebook.cells[index].kind != kind else { return }
            notebook.cells[index].kind = kind
            notebook.cells[index].clearOutputs()
        }
        if kind == .markdown { editingMarkdown.insert(id) } else { editingMarkdown.remove(id) }
    }

    func clearAllOutputs() {
        update { $0.clearAllOutputs() }
    }
}
