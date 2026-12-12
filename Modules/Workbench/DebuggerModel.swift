import Foundation
import Observation
import Execution

/// Débogueur Python : points d'arrêt par onglet, exécution pas à pas,
/// pile d'appels et variables à chaque pause.
///
/// Le programme tourne dans son propre processus (jamais le processus préchauffé
/// du rendu en direct) ; arrêter le débogage le tue.
@MainActor
@Observable
final class DebuggerModel {
    enum State: Equatable {
        case idle
        case running
        case paused(DebugPause)
    }

    private(set) var state = State.idle
    /// Sortie du programme débogué (print, erreurs…).
    private(set) var output = PythonRunOutput()
    /// Onglet en cours de débogage.
    private(set) var documentID: UUID?
    /// Points d'arrêt (lignes à partir de 1) par onglet.
    private(set) var breakpoints: [UUID: Set<Int>] = [:]
    /// Python introuvable : le débogueur ne peut pas démarrer.
    let isAvailable: Bool

    private let runner: PythonRunner?
    /// Dossiers de paquets pip (venv du projet, paquets de l'app), fournis par `AppModel`.
    @ObservationIgnored var extraPythonPaths: @MainActor () -> [URL] = { [] }
    private let workspace: WorkspaceSession
    private var session: PythonDebugSession?
    private var task: Task<Void, Never>?
    /// Les points d'arrêt ont changé pendant la pause : on les renvoie avec la prochaine commande.
    private var breakpointsDirty = false

    init(workspace: WorkspaceSession) {
        self.workspace = workspace
        runner = PythonLocator.defaultInterpreter().map { PythonRunner(interpreter: $0) }
        isAvailable = runner != nil
    }

    var isActive: Bool { state != .idle }

    var isPaused: Bool {
        if case .paused = state { return true }
        return false
    }

    var pause: DebugPause? {
        if case .paused(let pause) = state { return pause }
        return nil
    }

    /// Ligne en pause dans cet onglet (nil s'il n'est pas débogué ou pas en pause).
    func pausedLine(in documentID: UUID) -> Int? {
        guard documentID == self.documentID else { return nil }
        return pause?.line
    }

    func breakpoints(in documentID: UUID) -> Set<Int> {
        breakpoints[documentID] ?? []
    }

    func toggleBreakpoint(line: Int, in documentID: UUID) {
        var lines = breakpoints[documentID] ?? []
        if lines.contains(line) { lines.remove(line) } else { lines.insert(line) }
        breakpoints[documentID] = lines.isEmpty ? nil : lines
        if documentID == self.documentID, isActive { breakpointsDirty = true }
    }

    func clearBreakpoints(in documentID: UUID) {
        breakpoints[documentID] = nil
        if documentID == self.documentID, isActive { breakpointsDirty = true }
    }

    /// Lance le débogage d'un onglet Python. Sans point d'arrêt, s'arrête sur la première ligne.
    func start(_ document: EditorDocument, safeMode: Bool) {
        guard let runner, document.language == .python else { return }
        stop()
        let lines = breakpoints(in: document.id)
        let request = PythonRunRequest(
            code: document.text,
            fileName: document.name,
            safeMode: safeMode,
            timeout: .seconds(3600),
            workingDirectory: workspace.directory,
            extraPaths: extraPythonPaths()
        )
        let session = runner.debug(request, breakpoints: lines, stopOnEntry: lines.isEmpty)
        self.session = session
        documentID = document.id
        output = PythonRunOutput()
        state = .running
        breakpointsDirty = false
        task = Task { [weak self] in
            for await event in session.events {
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: PythonRunEvent) {
        output.apply(event)
        switch event {
        case .message(.paused(let pause)):
            state = .paused(pause)
            if documentID != workspace.selectedID, let documentID { workspace.select(documentID) }
            workspace.reveal(line: pause.line)
        case .finished:
            state = .idle
            session = nil
        default:
            break
        }
    }

    func send(_ command: DebugCommand) {
        guard isPaused, let session else { return }
        var lines: Set<Int>?
        if breakpointsDirty, let documentID {
            lines = breakpoints(in: documentID)
            breakpointsDirty = false
        }
        output.pause = nil
        state = .running
        session.send(command, breakpoints: lines)
    }

    /// Arrête le programme débogué (le processus est tué si besoin).
    func stop() {
        session?.send(.stop)
        task?.cancel()
        task = nil
        session = nil
        if isActive { state = .idle }
    }
}
