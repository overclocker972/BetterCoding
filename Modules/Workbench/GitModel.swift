import Foundation
import Observation
import AppKit
import Core
import GitKit

/// État Git du projet ouvert : branche, fichiers modifiés, contenu au dernier commit
/// (pour la marge de l'éditeur) et actions (indexer, commit, branches…).
///
/// Se met à jour tout seul (ouverture de projet, enregistrement, retour dans l'app),
/// avec un petit délai pour regrouper les changements rapprochés.
@Observable
@MainActor
final class GitModel {
    /// Dépôt trouvé à partir du projet (nil : pas de dépôt ou Git absent).
    private(set) var repository: GitRepository?
    private(set) var snapshot: GitSnapshot?
    private(set) var branches: [String] = []
    /// Une action Git est en cours (boutons désactivés).
    private(set) var isBusy = false
    /// Au moins une recherche de dépôt a eu lieu pour le dossier actuel.
    private(set) var hasLoaded = false
    var errorMessage: String?
    var commitMessage = ""
    /// Ce que montre la barre latérale : explorateur, Git ou leçons.
    var sidebarMode: SidebarMode = .explorer
    /// La barre latérale montre le panneau Git au lieu de l'explorateur.
    var showsPanel: Bool {
        get { sidebarMode == .git }
        set { sidebarMode = newValue ? .git : .explorer }
    }

    /// Git est installé sur ce Mac.
    let isGitAvailable = GitCommand.executable != nil

    /// Dossier à partir duquel le dépôt est cherché (projet, sinon dossier de l'onglet).
    @ObservationIgnored private(set) var anchor: URL?
    /// Statut par chemin de fichier (tel qu'affiché dans l'explorateur).
    private var statusByPath: [String: GitFileChange] = [:]
    /// Dossiers qui contiennent au moins un fichier modifié.
    private var changedFolders: Set<String> = []
    /// Contenu au dernier commit, par chemin ("" : fichier nouveau ; nil : pas suivi).
    private var bases: [String: String?] = [:]
    @ObservationIgnored private var loadingBases: Set<String> = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private let workspace: WorkspaceSession

    init(workspace: WorkspaceSession) {
        self.workspace = workspace
    }

    var isRepository: Bool { repository != nil }

    /// Nombre de fichiers modifiés (badge du panneau).
    var changeCount: Int { snapshot?.changes.count ?? 0 }

    // MARK: - Mise à jour

    /// Change le dossier suivi (projet ouvert, onglet hors projet…).
    func setAnchor(_ url: URL?) {
        let standardized = url?.standardizedFileURL
        guard standardized != anchor else { return }
        anchor = standardized
        repository = nil
        snapshot = nil
        branches = []
        statusByPath = [:]
        changedFolders = []
        bases = [:]
        errorMessage = nil
        hasLoaded = false
        scheduleRefresh(after: .zero)
    }

    /// Relit le statut un peu plus tard (les demandes rapprochées n'en font qu'une).
    func scheduleRefresh(after delay: Duration = .milliseconds(300)) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Relit tout de suite le statut, les branches et le contenu des onglets au dernier commit.
    func refresh() async {
        guard isGitAvailable, let anchor else {
            clearRepository()
            hasLoaded = true
            return
        }
        let found = await GitRepository.discover(from: anchor)
        guard !Task.isCancelled, anchor == self.anchor else { return }
        guard let found else {
            clearRepository()
            hasLoaded = true
            return
        }
        do {
            let status = try await found.status()
            let names = (try? await found.branches()) ?? []
            guard !Task.isCancelled, anchor == self.anchor else { return }
            if repository != found { bases = [:] }
            repository = found
            if snapshot != status { snapshot = status }
            if branches != names { branches = names }
            index(status, in: found, anchor: anchor)
        } catch {
            guard anchor == self.anchor else { return }
            Log.app.error("Statut Git impossible : \(error.localizedDescription)")
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
        reloadBases()
    }

    private func clearRepository() {
        repository = nil
        snapshot = nil
        branches = []
        statusByPath = [:]
        changedFolders = []
        bases = [:]
    }

    /// Range les fichiers modifiés par chemin, et note les dossiers qui les contiennent.
    private func index(_ status: GitSnapshot, in repository: GitRepository, anchor: URL) {
        let anchorPath = anchor.path
        let resolvedAnchor = anchor.resolvingSymlinksInPath().path
        var byPath: [String: GitFileChange] = [:]
        var folders: Set<String> = []
        for change in status.changes {
            let path = displayPath(of: change.path, in: repository, anchorPath: anchorPath, resolvedAnchor: resolvedAnchor)
            byPath[path] = change
            var folder = (path as NSString).deletingLastPathComponent
            while folder.count > anchorPath.count, folder.hasPrefix(anchorPath) {
                folders.insert(folder)
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        if statusByPath != byPath { statusByPath = byPath }
        if changedFolders != folders { changedFolders = folders }
    }

    /// Chemin d'un fichier du dépôt tel que l'explorateur l'affiche (le projet peut passer
    /// par un lien symbolique, comme /tmp → /private/tmp).
    private func displayPath(of relativePath: String, in repository: GitRepository,
                             anchorPath: String, resolvedAnchor: String) -> String {
        let absolute = repository.url(for: relativePath).path
        if resolvedAnchor != anchorPath, absolute.hasPrefix(resolvedAnchor + "/") {
            return anchorPath + absolute.dropFirst(resolvedAnchor.count)
        }
        return absolute
    }

    // MARK: - Lecture (explorateur, marge)

    private static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    /// Statut d'un fichier (nil : inchangé ou hors dépôt).
    func change(for url: URL) -> GitFileChange? { statusByPath[Self.key(url)] }

    /// Le dossier contient au moins un fichier modifié.
    func folderHasChanges(_ url: URL) -> Bool { changedFolders.contains(Self.key(url)) }

    /// URL d'un fichier du statut, telle que l'explorateur et les onglets l'utilisent.
    func url(for change: GitFileChange) -> URL? {
        guard let repository else { return nil }
        if let path = statusByPath.first(where: { $0.value.path == change.path })?.key {
            return URL(fileURLWithPath: path)
        }
        return repository.url(for: change.path)
    }

    /// Contenu du fichier au dernier commit, pour la marge de l'éditeur.
    /// "" pour un fichier nouveau ; nil hors dépôt, ou pendant la première lecture
    /// (la vue se redessine quand le contenu arrive).
    func baseContent(for url: URL) -> String? {
        guard repository != nil else { return nil }
        let key = Self.key(url)
        if let base = bases[key] { return base }
        loadBase(key)
        return nil
    }

    private func loadBase(_ key: String) {
        guard let repository, !loadingBases.contains(key) else { return }
        loadingBases.insert(key)
        Task { [weak self] in
            guard let self else { return }
            let base = await self.fetchBase(key, in: repository)
            self.loadingBases.remove(key)
            guard self.repository == repository else { return }
            if self.bases[key] != .some(base) { self.bases[key] = .some(base) }
        }
    }

    /// Relit les contenus déjà connus (un commit ou un changement de branche les change).
    /// Les anciens restent affichés jusqu'à l'arrivée des nouveaux : la marge ne clignote pas.
    private func reloadBases() {
        guard repository != nil else { return }
        for key in bases.keys { loadBase(key) }
    }

    private func fetchBase(_ key: String, in repository: GitRepository) async -> String? {
        if let change = statusByPath[key], change.isUntracked || change.staged == .added {
            return ""
        }
        guard let relative = repository.relativePath(of: URL(fileURLWithPath: key)) else { return nil }
        return await repository.headContent(of: relative)
    }

    // MARK: - Actions

    func stage(_ change: GitFileChange) {
        perform { try await $0.stage([change.path]) }
    }

    func stageAll() {
        perform { try await $0.stageAll() }
    }

    func unstage(_ change: GitFileChange) {
        let paths = [change.path] + (change.originalPath.map { [$0] } ?? [])
        let hasCommits = snapshot?.hasCommits ?? true
        perform { try await $0.unstage(paths, hasCommits: hasCommits) }
    }

    /// Annule les modifications d'un fichier. Un fichier nouveau (non suivi) part à la corbeille.
    func discard(_ change: GitFileChange) {
        guard let repository else { return }
        if change.isUntracked {
            let url = repository.url(for: change.path)
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                errorMessage = error.localizedDescription
            }
            workspace.reloadTree()
            scheduleRefresh(after: .zero)
            return
        }
        perform(reloadsDocuments: true) { try await $0.discard([change.path]) }
    }

    /// Commit des fichiers indexés. Si rien n'est indexé, tout est indexé d'abord.
    func commit() {
        let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            errorMessage = L("git.error.emptyMessage")
            return
        }
        let stageEverything = snapshot?.staged.isEmpty ?? true
        perform { [weak self] repository in
            if stageEverything { try await repository.stageAll() }
            try await repository.commit(message: message)
            self?.commitMessage = ""
        }
    }

    var canCommit: Bool {
        !isBusy && changeCount > 0 && !commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func switchBranch(to name: String) {
        guard name != snapshot?.branch else { return }
        perform(reloadsDocuments: true) { try await $0.switchBranch(to: name) }
    }

    func createBranch(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard GitRepository.isValidBranchName(name) else {
            errorMessage = L("git.error.branchName")
            return
        }
        perform { try await $0.createBranch(name) }
    }

    /// Crée un dépôt dans le dossier du projet.
    func initializeRepository() {
        guard let anchor, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        Task {
            do {
                try await GitRepository.initialize(at: anchor)
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
            await refresh()
        }
    }

    /// Lance une action Git : les frappes en attente sont d'abord enregistrées,
    /// puis le statut est relu (et les onglets, si les fichiers ont pu changer).
    private func perform(reloadsDocuments: Bool = false,
                         _ action: @escaping @MainActor (GitRepository) async throws -> Void) {
        guard let repository, !isBusy else { return }
        workspace.saveAll()
        isBusy = true
        errorMessage = nil
        Task {
            do {
                try await action(repository)
            } catch {
                Log.app.error("Action Git impossible : \(error.localizedDescription)")
                errorMessage = error.localizedDescription
            }
            if reloadsDocuments {
                workspace.reloadDocumentsFromDisk()
                workspace.reloadTree()
            }
            isBusy = false
            await refresh()
        }
    }
}

/// Contenu de la barre latérale.
enum SidebarMode: Equatable, Sendable {
    case explorer, git, lessons
}
