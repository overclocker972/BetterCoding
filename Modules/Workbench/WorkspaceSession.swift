public import Foundation
public import Observation
public import LivePreview
import Core

/// Langage d'un document, déduit de son extension.
public enum DocumentLanguage: String, Sendable {
    case python, html, other

    init(fileName: String) {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "py", "pyw": self = .python
        case "html", "htm": self = .html
        default: self = .other
        }
    }

    var systemImage: String {
        switch self {
        case .python: "chevron.left.forwardslash.chevron.right"
        case .html: "globe"
        case .other: "doc.text"
        }
    }
}

/// Document ouvert dans l'éditeur.
public struct EditorDocument: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var text: String
    public var language: DocumentLanguage { DocumentLanguage(fileName: name) }
}

/// Documents ouverts, document actif, curseur et demandes de navigation.
///
/// Tant que l'explorateur de projets n'existe pas, deux brouillons (`index.html`,
/// `main.py`) sont gardés dans Application Support et enregistrés automatiquement.
@MainActor
@Observable
public final class WorkspaceSession {
    public private(set) var documents: [EditorDocument]
    public var selectedID: EditorDocument.ID {
        didSet { UserDefaults.standard.set(selected.name, forKey: Self.selectedDocumentKey) }
    }
    static let selectedDocumentKey = "BetterCoding.selectedDocument"
    /// Ligne du curseur (1 = première ligne).
    public var cursorLine = 1
    /// Demande « afficher cette ligne dans l'éditeur » (aperçu → code, problèmes…).
    public private(set) var revealRequest: LineHighlightRequest?
    /// Dossier des brouillons (sert aussi d'URL de base à l'aperçu web).
    public let directory: URL

    @ObservationIgnored private var saveTasks: [EditorDocument.ID: Task<Void, Never>] = [:]

    public init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding/Scratch", directoryHint: .isDirectory)
        self.directory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func load(_ name: String, default sample: String) -> EditorDocument {
            let url = dir.appending(path: name)
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? sample
            return EditorDocument(id: UUID(), name: name, text: text)
        }
        let docs = [load("index.html", default: SampleCode.html), load("main.py", default: SampleCode.python)]
        documents = docs
        // Restauration de session : rouvre le dernier document affiché.
        let lastName = UserDefaults.standard.string(forKey: Self.selectedDocumentKey)
        selectedID = docs.first { $0.name == lastName }?.id ?? docs[0].id
    }

    public var selected: EditorDocument {
        documents.first { $0.id == selectedID } ?? documents[0]
    }

    public func select(_ id: EditorDocument.ID) {
        guard id != selectedID else { return }
        selectedID = id
        cursorLine = 1
    }

    /// Met à jour le texte d'un document et planifie son enregistrement (0,8 s après la dernière frappe).
    public func updateText(_ text: String, for id: EditorDocument.ID) {
        guard let index = documents.firstIndex(where: { $0.id == id }), documents[index].text != text else { return }
        documents[index].text = text
        let url = directory.appending(path: documents[index].name)
        saveTasks[id]?.cancel()
        saveTasks[id] = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                Log.app.error("Enregistrement impossible : \(error.localizedDescription)")
            }
        }
    }

    /// Place le curseur sur une ligne et la fait clignoter dans l'éditeur.
    public func reveal(line: Int) {
        revealRequest = LineHighlightRequest(line: line)
    }
}
