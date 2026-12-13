import Foundation
import Observation
import Core
import SettingsStore

/// Historique local des fichiers : copies faites à l'ouverture, à l'enregistrement
/// et avant chaque écriture de l'IA ; fenêtre pour comparer et restaurer.
///
/// Les copies s'écrivent sur une file à part : l'éditeur n'attend jamais le disque.
@MainActor
@Observable
final class HistoryModel {
    /// Fichier dont la fenêtre « Historique » montre les versions.
    var target: URL?
    var isPresented: Bool {
        get { target != nil }
        set { if !newValue { target = nil } }
    }
    private(set) var entries: [LocalHistory.Entry] = []
    var selectedEntryID: LocalHistory.Entry.ID? {
        didSet { loadSelectedText() }
    }
    /// Texte de la version choisie.
    private(set) var selectedText: String?
    /// Texte actuel du fichier (onglet ouvert, sinon disque).
    private(set) var currentText = ""
    /// Place occupée par tout l'historique, en octets.
    private(set) var totalSize = 0
    /// Ce qui a changé depuis la version choisie ; `nil` pendant le calcul ou si le texte est trop long.
    private(set) var diff: HistoryDiff.Result?
    private(set) var isDiffTooLarge = false
    @ObservationIgnored private var diffGeneration = 0
    private static let maxDiffLines = 5000

    @ObservationIgnored private let workspace: WorkspaceSession
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let queue = DispatchQueue(label: "BetterCoding.history", qos: .utility)
    /// Dernière copie « avant l'IA » par fichier : une seule par réponse, pas une par ligne écrite.
    @ObservationIgnored private var lastAICopy: [URL: Date] = [:]
    private static let aiCopyInterval: TimeInterval = 30

    init(workspace: WorkspaceSession, settings: AppSettings) {
        self.workspace = workspace
        self.settings = settings
    }

    private var store: LocalHistory {
        LocalHistory(maxEntries: settings.values.historyMaxEntries)
    }

    // MARK: Copies

    /// Garde une copie de `text` pour `url`, si l'historique est activé.
    func record(_ text: String, for url: URL, reason: LocalHistory.Reason) {
        guard settings.values.historyEnabled else { return }
        let store = store
        let now = Date.now
        queue.async { store.record(text, for: url, reason: reason, now: now) }
    }

    /// Copie faite juste avant que l'IA n'écrive : au plus une toutes les 30 s par fichier.
    func recordBeforeAI(_ text: String, for url: URL) {
        let url = url.standardizedFileURL
        let now = Date.now
        if let last = lastAICopy[url], now.timeIntervalSince(last) < Self.aiCopyInterval { return }
        lastAICopy[url] = now
        record(text, for: url, reason: .beforeAI)
    }

    // MARK: Fenêtre

    /// Ouvre la fenêtre pour `url` (par défaut l'onglet affiché).
    func show(for url: URL? = nil) {
        guard let url = (url ?? workspace.selected?.url)?.standardizedFileURL else { return }
        // Les copies en attente sont écrites avant de lire la liste.
        if let document = workspace.documents.first(where: { $0.url == url }) {
            record(document.text, for: url, reason: .saved)
        }
        target = url
        reload()
    }

    func reload() {
        guard let target else { return }
        let store = store
        queue.sync {}
        entries = store.entries(for: target)
        currentText = workspace.documents.first(where: { $0.url == target })?.text
            ?? (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        if selectedEntryID == nil || !entries.contains(where: { $0.id == selectedEntryID }) {
            // La plus récente est souvent l'état actuel : on propose la précédente.
            selectedEntryID = entries.first(where: { store.text(of: $0) != currentText })?.id ?? entries.first?.id
        } else {
            loadSelectedText()
        }
        refreshSize()
    }

    var selectedEntry: LocalHistory.Entry? {
        entries.first { $0.id == selectedEntryID }
    }

    /// Remet le fichier à la version choisie (l'état actuel est gardé avant).
    func restore() {
        guard let target, let text = selectedText else { return }
        let store = store
        let current = currentText
        if settings.values.historyEnabled {
            queue.sync { _ = store.record(current, for: target, reason: .beforeRestore) }
        }
        if workspace.open(target), let document = workspace.selected, document.url == target {
            workspace.updateText(text, for: document.id)
            workspace.saveAll()
        } else {
            do {
                try text.write(to: target, atomically: true, encoding: .utf8)
            } catch {
                Log.app.error("Restauration impossible : \(error.localizedDescription)")
                return
            }
        }
        reload()
    }

    /// Efface les versions du fichier affiché.
    func clearCurrent() {
        guard let target else { return }
        let store = store
        queue.sync { store.clear(for: target) }
        selectedEntryID = nil
        reload()
    }

    /// Efface tout l'historique (réglages).
    func clearAll() {
        let store = store
        queue.sync { store.clearAll() }
        lastAICopy = [:]
        entries = []
        selectedEntryID = nil
        refreshSize()
    }

    func refreshSize() {
        let store = store
        Task.detached(priority: .utility) {
            let size = store.totalSize()
            await MainActor.run { [weak self] in self?.totalSize = size }
        }
    }

    private func loadSelectedText() {
        selectedText = selectedEntry.flatMap { store.text(of: $0) }
        computeDiff()
    }

    /// Calcule les différences hors du fil principal ; seul le dernier calcul demandé compte.
    private func computeDiff() {
        diffGeneration += 1
        let generation = diffGeneration
        diff = nil
        guard let old = selectedText else { isDiffTooLarge = false; return }
        let new = currentText
        let lines = max(old.utf8.count(where: { $0 == 10 }), new.utf8.count(where: { $0 == 10 }))
        isDiffTooLarge = lines > Self.maxDiffLines
        guard !isDiffTooLarge else { return }
        Task.detached(priority: .userInitiated) {
            let result = HistoryDiff.compute(old: old, new: new)
            await MainActor.run { [weak self] in
                guard let self, self.diffGeneration == generation else { return }
                self.diff = result
            }
        }
    }
}
