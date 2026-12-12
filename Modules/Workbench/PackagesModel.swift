import Foundation
import Observation
import Execution

/// Gestionnaire de paquets Python : installer / supprimer avec pip,
/// pour tous les projets (dossier de l'app) ou dans le `.venv` du projet ouvert.
///
/// Le réseau n'est utilisé que lorsque l'utilisateur demande une installation.
@MainActor
@Observable
final class PackagesModel {
    enum Scope: Hashable { case user, project }

    /// Feuille « Paquets Python » affichée.
    var isPresented = false
    /// Texte du champ « Paquets à installer ».
    var query = ""
    var scope = Scope.user
    private(set) var packages: [InstalledPackage] = []
    private(set) var log: [String] = []
    private(set) var isBusy = false
    private(set) var isLoadingList = false
    private(set) var errorMessage: String?
    /// Python introuvable : rien ne peut être installé.
    private(set) var isUnavailable = false
    /// Le projet ouvert a un venv utilisable.
    private(set) var projectEnvironment: VirtualEnvironment?

    @ObservationIgnored private let workspace: WorkspaceSession
    @ObservationIgnored private var manager: PythonPackages?
    @ObservationIgnored private var loading: Task<PythonPackages?, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    private static let maxLogLines = 300

    init(workspace: WorkspaceSession) {
        self.workspace = workspace
        loading = Task.detached(priority: .utility) {
            PythonLocator.defaultInterpreter().flatMap { PythonPackages.load(interpreter: $0) }
        }
        Task { [weak self] in
            let manager = await self?.loading?.value
            guard let self else { return }
            self.manager = manager
            isUnavailable = manager == nil
        }
    }

    /// Dossier du projet : celui ouvert dans l'explorateur, sinon celui du fichier actif.
    var projectFolder: URL { workspace.projectRoot ?? workspace.directory }

    /// Version de Python utilisée (ex. « 3.13 »).
    var pythonVersion: String? { manager?.version }

    /// Dossiers ajoutés à `sys.path` à chaque exécution.
    func searchPaths() -> [URL] {
        manager?.searchPaths(project: projectFolder) ?? []
    }

    /// Ouvre la feuille, avec éventuellement un paquet déjà saisi (module manquant).
    func present(installing package: String? = nil) {
        if let package { query = package }
        errorMessage = nil
        isPresented = true
        Task { await refresh() }
    }

    func refresh() async {
        guard let manager = await resolvedManager() else { return }
        projectEnvironment = manager.projectEnvironment(in: projectFolder)
        if scope == .project, projectEnvironment == nil {
            packages = []
            return
        }
        isLoadingList = true
        defer { isLoadingList = false }
        do {
            packages = try await manager.list(target(manager))
        } catch {
            packages = []
            errorMessage = error.localizedDescription
        }
    }

    func install() {
        let specs = PythonPackages.specs(from: query)
        guard !specs.isEmpty else { return }
        perform { manager, target in manager.install(specs, into: target) } onSuccess: { [weak self] in
            self?.query = ""
        }
    }

    func uninstall(_ package: InstalledPackage) {
        perform { manager, target in manager.uninstall(package.name, from: target) }
    }

    /// Crée `.venv` dans le dossier du projet, puis bascule dessus.
    func createEnvironment() {
        let folder = projectFolder
        perform(creating: true) { manager, _ in manager.createEnvironment(in: folder) } onSuccess: { [weak self] in
            self?.scope = .project
        }
    }

    func cancel() {
        job?.cancel()
    }

    // MARK: - Interne

    private func resolvedManager() async -> PythonPackages? {
        if let manager { return manager }
        let loaded = await loading?.value
        manager = loaded
        isUnavailable = loaded == nil
        return loaded
    }

    private func target(_ manager: PythonPackages) -> PythonPackages.Target {
        if scope == .project, let environment = manager.projectEnvironment(in: projectFolder) {
            return .environment(environment)
        }
        return .user
    }

    private func perform(
        creating: Bool = false,
        _ command: @escaping (PythonPackages, PythonPackages.Target) -> AsyncThrowingStream<String, any Error>,
        onSuccess: (@MainActor () -> Void)? = nil
    ) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        log.removeAll()
        job = Task { [weak self] in
            guard let self else { return }
            defer { isBusy = false }
            guard let manager = await resolvedManager() else { return }
            if !creating, scope == .project, manager.projectEnvironment(in: projectFolder) == nil {
                errorMessage = L("packages.noVenv")
                return
            }
            do {
                for try await line in command(manager, target(manager)) {
                    appendLog(line)
                }
                onSuccess?()
            } catch is CancellationError {
                appendLog(L("packages.cancelled"))
            } catch {
                errorMessage = error.localizedDescription
            }
            await refresh()
        }
    }

    private func appendLog(_ line: String) {
        log.append(line)
        if log.count > Self.maxLogLines { log.removeFirst(log.count - Self.maxLogLines) }
    }
}
