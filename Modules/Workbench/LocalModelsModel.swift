import Foundation
import Observation
import SettingsStore
import AIEngine
import LocalModels
import LocalInference

/// Modèles d'IA locaux : bibliothèque, téléchargements (avec reprise) et choix du moteur.
///
/// Vit dans `AppModel` : un téléchargement continue même si la fenêtre Réglages se ferme.
@Observable
@MainActor
final class LocalModelsModel {
    /// Téléchargement en cours.
    struct Progress: Equatable {
        var received: Int64
        var total: Int64?

        var fraction: Double? {
            guard let total, total > 0 else { return nil }
            return min(1, Double(received) / Double(total))
        }
    }

    private(set) var installed: [InstalledModel] = []
    /// Téléchargements en cours, par nom de fichier.
    private(set) var downloads: [String: Progress] = [:]
    /// Téléchargements interrompus (fichier `.part` gardé), par nom de fichier → octets reçus.
    private(set) var paused: [String: Int64] = [:]
    /// Dernière erreur par nom de fichier (téléchargement).
    private(set) var errors: [String: String] = [:]
    /// Erreur du dernier import ou de la dernière suppression.
    private(set) var libraryError: String?
    private(set) var isImporting = false

    let library: ModelLibrary
    private let downloader: ModelDownloader
    private let settings: AppSettings
    private let chat: AIChatModel
    private var tasks: [String: Task<Void, Never>] = [:]

    init(settings: AppSettings, chat: AIChatModel, library: ModelLibrary = .shared) {
        self.settings = settings
        self.chat = chat
        self.library = library
        self.downloader = ModelDownloader(library: library)
        refresh()
        // Modèle enregistré supprimé entre-temps : on revient à Apple Intelligence.
        let provider = ProviderChoice.provider(for: settings.values.aiProviderID, library: library)
        if provider.id != settings.values.aiProviderID { settings.values.aiProviderID = provider.id }
        chat.use(provider)
    }

    // MARK: - Bibliothèque

    /// Relit le dossier des modèles.
    func refresh() {
        installed = library.installed()
        var partials: [String: Int64] = [:]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: library.directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        )) ?? []
        for url in items where url.pathExtension == "part" {
            let name = url.deletingPathExtension().lastPathComponent
            guard downloads[name] == nil else { continue }
            partials[name] = ModelLibrary.size(of: url)
        }
        paused = partials
    }

    var totalSize: Int64 { installed.reduce(0) { $0 + $1.sizeOnDisk } }

    /// Modèles utilisables comme moteur (GGUF ; MLX arrivera plus tard).
    var selectableModels: [InstalledModel] { installed.filter { $0.format == .gguf } }

    func isInstalled(_ fileName: String) -> Bool { installed.contains { $0.id == fileName } }

    /// Taille de contexte utilisée pour ce modèle (la même que `LlamaProvider`).
    static func contextSize(for catalog: CatalogModel?) -> Int {
        catalog.map { min($0.contextSize, 8192) } ?? 4096
    }

    /// Mémoire estimée pendant l'utilisation d'un modèle installé.
    static func estimatedMemory(of model: InstalledModel) -> Int64 {
        ModelCompatibility.estimatedMemory(fileSize: model.sizeOnDisk,
                                           contextSize: contextSize(for: model.catalogModel))
    }

    /// Mémoire estimée pour un modèle du catalogue avant de le télécharger.
    static func estimatedMemory(of model: CatalogModel, _ quantization: Quantization) -> Int64 {
        ModelCompatibility.estimatedMemory(fileSize: model.estimatedFileSize(quantization),
                                           contextSize: contextSize(for: model))
    }

    /// Copie un fichier GGUF choisi par l'utilisateur (en arrière-plan : il peut peser des Go).
    func importModel(at url: URL) {
        guard !isImporting else { return }
        isImporting = true
        libraryError = nil
        let library = library
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<InstalledModel, any Error> in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return Result { try library.importModel(at: url) }
            }.value
            isImporting = false
            if case .failure(let error) = result { libraryError = Self.describe(error) }
            refresh()
        }
    }

    /// Supprime un modèle ; s'il était utilisé, on revient à Apple Intelligence.
    func delete(_ model: InstalledModel) {
        libraryError = nil
        if settings.values.aiProviderID == ProviderChoice.id(for: model) {
            select(ProviderChoice.appleID)
        }
        do {
            try library.delete(model)
        } catch {
            libraryError = Self.describe(error)
        }
        refresh()
    }

    // MARK: - Moteur d'IA

    var selectedID: String { settings.values.aiProviderID }

    /// Change de moteur et l'enregistre. Libère la mémoire du modèle local abandonné.
    func select(_ id: String) {
        let provider = ProviderChoice.provider(for: id, library: library)
        let previous = chat.provider
        settings.values.aiProviderID = provider.id
        chat.use(provider)
        if previous is LlamaProvider, previous.id != provider.id {
            LlamaRuntime.unload()
        }
    }

    // MARK: - Téléchargements

    func download(_ model: CatalogModel, _ quantization: Quantization) {
        let fileName = model.fileName(quantization)
        guard tasks[fileName] == nil, !isInstalled(fileName) else { return }
        errors[fileName] = nil
        downloads[fileName] = Progress(received: paused[fileName] ?? 0, total: nil)
        paused[fileName] = nil
        let stream = downloader.download(from: model.downloadURL(quantization), fileName: fileName)
        tasks[fileName] = Task { [weak self] in
            do {
                for try await event in stream {
                    switch event {
                    case .progress(let received, let total):
                        self?.downloads[fileName] = Progress(received: received, total: total)
                    case .finished:
                        break
                    }
                }
            } catch is CancellationError {
                // Annulé : le fichier partiel reste pour reprendre.
            } catch {
                self?.errors[fileName] = Self.describe(error)
            }
            self?.finishDownload(fileName)
        }
    }

    /// Met en pause : le fichier partiel est gardé, « Reprendre » repart de là.
    func cancel(_ fileName: String) {
        tasks[fileName]?.cancel()
    }

    /// Abandonne un téléchargement interrompu et efface le fichier partiel.
    func discard(_ fileName: String) {
        tasks[fileName]?.cancel()
        downloader.discardPartial(for: fileName)
        errors[fileName] = nil
        refresh()
    }

    private func finishDownload(_ fileName: String) {
        tasks[fileName] = nil
        downloads[fileName] = nil
        refresh()
    }

    // MARK: - Messages

    /// Message clair pour une erreur de téléchargement, d'import ou de suppression.
    static func describe(_ error: any Error) -> String {
        let size = ModelCompatibility.format(bytes:)
        switch error {
        case let error as DownloadError:
            switch error {
            case .httpStatus(let code):
                return String(format: L("models.error.http"), code)
            case .notAModel:
                return L("models.error.notAModel")
            case .notEnoughSpace(let needed, let available):
                return String(format: L("models.error.space"), size(needed), size(available))
            case .alreadyInstalled:
                return L("models.error.already")
            case .incomplete(let received, let expected):
                return String(format: L("models.error.incomplete"), size(received), size(expected))
            }
        case let error as ModelLibrary.Failure:
            switch error {
            case .notAModel: return L("models.error.importNotModel")
            case .alreadyInstalled: return L("models.error.already")
            }
        case let error as URLError:
            return String(format: L("models.error.network"), error.localizedDescription)
        default:
            return String(format: L("models.error.other"), error.localizedDescription)
        }
    }
}
