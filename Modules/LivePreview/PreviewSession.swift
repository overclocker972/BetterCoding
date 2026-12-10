public import Foundation
public import Observation

/// État partagé de l'aperçu en direct (panneau principal et fenêtre détachée).
@MainActor
@Observable
public final class PreviewSession {
    public enum Status: Equatable, Sendable {
        case idle
        case rendering
        case ready
    }

    /// Erreur signalée par un badge. `keepsLastRender` : le rendu affiché est le
    /// dernier rendu valide (voilé), le code courant n'a pas pu être rendu.
    public struct Issue: Equatable, Sendable {
        public var message: String
        public var line: Int?
        public var keepsLastRender: Bool
    }

    public private(set) var document: PreviewDocument?
    public private(set) var status: Status = .idle
    public private(set) var issue: Issue?
    public private(set) var consoleEntries: [PreviewConsoleEntry] = []
    public private(set) var highlightRequest: LineHighlightRequest?

    public var device: PreviewDevice = .responsive
    public var customSize = CGSize(width: 1024, height: 768)
    public var landscape = false
    public var zoom: Double = 1
    public var linkMode = false
    public var isDetached = false

    /// Appelé quand l'utilisateur clique un élément de l'aperçu (aperçu → code).
    @ObservationIgnored public var onSelectLine: ((Int) -> Void)?

    private var revision = 0
    private let maxConsoleEntries = 500

    public init() {}

    /// Taille CSS simulée, `nil` = remplit le panneau.
    public var deviceSize: CGSize? {
        device == .custom ? customSize : device.size
    }

    /// Nombre d'erreurs JavaScript depuis le dernier rechargement.
    public var errorCount: Int {
        consoleEntries.lazy.filter { $0.level == .error }.count
    }

    /// Affiche un nouveau rendu.
    public func show(_ document: PreviewDocument, resetConsole: Bool = false) {
        revision += 1
        var next = document
        next.revision = revision
        if resetConsole { consoleEntries.removeAll() }
        self.document = next
        status = .ready
        issue = nil
    }

    public func markRendering() {
        status = .rendering
    }

    /// Le code a une erreur et n'a pas pu être rendu : le dernier rendu reste affiché, voilé.
    public func markStale(message: String, line: Int?) {
        status = document == nil ? .idle : .ready
        issue = Issue(message: message, line: line, keepsLastRender: document != nil)
    }

    /// Le rendu courant contient une erreur (ex. exception après un dessin partiel).
    public func flag(message: String, line: Int?) {
        issue = Issue(message: message, line: line, keepsLastRender: false)
    }

    public func markReady() {
        status = document == nil ? .idle : .ready
    }

    /// Surligne dans l'aperçu l'élément produit par cette ligne (code → aperçu).
    public func highlight(line: Int) {
        highlightRequest = LineHighlightRequest(line: line)
    }

    public func appendConsole(_ entry: PreviewConsoleEntry) {
        consoleEntries.append(entry)
        if consoleEntries.count > maxConsoleEntries {
            consoleEntries.removeFirst(consoleEntries.count - maxConsoleEntries)
        }
    }

    public func clearConsole() {
        consoleEntries.removeAll()
    }

    /// Le moteur de rendu (processus WebKit) a planté : on le signale dans la console.
    public func reportRendererCrash() {
        appendConsole(PreviewConsoleEntry(
            level: .error,
            text: String(localized: "Le moteur de l'aperçu s'est arrêté ; il a été relancé.", bundle: .module)
        ))
    }
}
