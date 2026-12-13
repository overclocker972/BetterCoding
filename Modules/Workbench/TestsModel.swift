import Foundation
import Observation
import Execution

/// Onglet « Tests » : lance pytest sur le projet (ou le fichier actif)
/// et affiche les résultats au fil de l'eau.
///
/// pytest tourne dans son propre processus ; en mode sûr, il est enfermé
/// par le noyau comme les autres exécutions.
@MainActor
@Observable
final class TestsModel {
    /// Résultats, dans l'ordre d'arrivée (un par test).
    private(set) var results: [TestResult] = []
    /// Sortie texte de pytest (résumé, erreurs d'import…).
    private(set) var output: [String] = []
    /// Nombre de tests trouvés par pytest.
    private(set) var collected: Int?
    private(set) var isRunning = false
    /// pytest n'est pas installé : proposer de l'installer.
    private(set) var pytestMissing = false
    /// Code de sortie de la dernière exécution (nil avant la fin).
    private(set) var exitCode: Int32?
    private(set) var errorMessage: String?
    /// Fichier visé par la dernière exécution (nil = tout le projet).
    private(set) var scopeName: String?
    /// Python introuvable : les tests ne peuvent pas être lancés.
    let isAvailable: Bool

    /// Dossiers de paquets pip (venv du projet, paquets de l'app), fournis par `AppModel`.
    @ObservationIgnored var extraPythonPaths: @MainActor () -> [URL] = { [] }
    /// Dossier où lancer pytest, fourni par `AppModel`.
    @ObservationIgnored var projectFolder: @MainActor () -> URL
    @ObservationIgnored private let workspace: WorkspaceSession
    @ObservationIgnored private let runner: PythonTestRunner?
    @ObservationIgnored private var task: Task<Void, Never>?
    private static let maxOutputLines = 2000

    init(workspace: WorkspaceSession) {
        self.workspace = workspace
        projectFolder = { [workspace] in workspace.projectRoot ?? workspace.directory }
        runner = PythonLocator.defaultInterpreter().map { PythonTestRunner(interpreter: $0) }
        isAvailable = runner != nil
    }

    var failureCount: Int { results.count { $0.outcome.isFailure } }
    var passedCount: Int { results.count { $0.outcome == .passed || $0.outcome == .xfailed } }
    var skippedCount: Int { results.count { $0.outcome == .skipped } }

    /// Le fichier actif est un fichier de tests Python lançable seul.
    var canRunCurrentFile: Bool {
        guard let document = workspace.selected, document.language == .python else { return false }
        return true
    }

    /// Résultats groupés par fichier (ordre d'arrivée conservé).
    var groups: [(file: String, results: [TestResult])] {
        var order: [String] = []
        var byFile: [String: [TestResult]] = [:]
        for result in results {
            let key = result.nodeID.components(separatedBy: "::").first ?? result.nodeID
            if byFile[key] == nil { order.append(key) }
            byFile[key, default: []].append(result)
        }
        return order.map { ($0, byFile[$0] ?? []) }
    }

    /// Lance tous les tests du projet.
    func runAll(safeMode: Bool) {
        start(paths: [], scopeName: nil, safeMode: safeMode)
    }

    /// Lance seulement les tests du fichier actif.
    func runCurrentFile(safeMode: Bool) {
        guard let document = workspace.selected, document.language == .python else { return }
        start(paths: [document.url.path], scopeName: document.name, safeMode: safeMode)
    }

    /// Relance la même sélection que la dernière fois.
    func rerun(safeMode: Bool) {
        if scopeName != nil { runCurrentFile(safeMode: safeMode) } else { runAll(safeMode: safeMode) }
    }

    func stop() {
        task?.cancel()
        task = nil
        if isRunning {
            isRunning = false
            output.append(L("tests.stopped"))
        }
    }

    /// Ouvre le fichier du test à la bonne ligne.
    func open(_ result: TestResult) {
        guard let file = result.file else { return }
        guard workspace.open(URL(filePath: file)) else { return }
        if let line = result.line { workspace.reveal(line: line) }
    }

    private func start(paths: [String], scopeName: String?, safeMode: Bool) {
        guard let runner else {
            errorMessage = L("tests.noPython")
            return
        }
        task?.cancel()
        workspace.saveAll()
        results = []
        output = []
        collected = nil
        exitCode = nil
        errorMessage = nil
        pytestMissing = false
        self.scopeName = scopeName
        isRunning = true
        let stream = runner.run(in: projectFolder(), paths: paths,
                                extraPaths: extraPythonPaths(), safeMode: safeMode)
        task = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
            }
            self?.isRunning = false
        }
    }

    private func handle(_ event: TestEvent) {
        switch event {
        case .output(let line):
            output.append(line)
            if output.count > Self.maxOutputLines { output.removeFirst(output.count - Self.maxOutputLines) }
        case .collected(let count):
            collected = count
        case .result(let result):
            if let index = results.firstIndex(where: { $0.id == result.id }) {
                results[index] = results[index].merged(with: result)
            } else {
                results.append(result)
            }
        case .pytestMissing:
            pytestMissing = true
        case .finished(let code):
            exitCode = code
            isRunning = false
        case .failed(let message):
            errorMessage = message
            isRunning = false
        }
    }
}
