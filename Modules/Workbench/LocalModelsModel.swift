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
        applyProviders()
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
    func contextSize(for catalog: CatalogModel?) -> Int {
        LlamaProvider.contextSize(for: catalog, requested: contextSetting)
    }

    /// Mémoire estimée pendant l'utilisation d'un modèle installé.
    func estimatedMemory(of model: InstalledModel) -> Int64 {
        ModelCompatibility.estimatedMemory(fileSize: model.sizeOnDisk,
                                           contextSize: contextSize(for: model.catalogModel))
    }

    /// Mémoire estimée pour un modèle du catalogue avant de le télécharger.
    func estimatedMemory(of model: CatalogModel, _ quantization: Quantization) -> Int64 {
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

    /// Supprime un modèle ; les usages qui s'en servaient reviennent à Apple Intelligence / au chat.
    func delete(_ model: InstalledModel) {
        libraryError = nil
        let id = ProviderChoice.id(for: model)
        if settings.values.aiProviderID == id { settings.values.aiProviderID = ProviderChoice.appleID }
        settings.values.aiUseProviderIDs = settings.values.aiUseProviderIDs.filter { $0.value != id }
        applyProviders()
        do {
            try library.delete(model)
        } catch {
            libraryError = Self.describe(error)
        }
        refresh()
    }

    // MARK: - Moteur d'IA

    var selectedID: String { settings.values.aiProviderID }

    /// Usages qui peuvent avoir leur propre moteur (le chat utilise le moteur principal).
    static let separateUses: [AIUse] = [.completion, .debugging, .lessons]

    /// Taille de contexte choisie ; `nil` = automatique.
    var contextSetting: Int? {
        settings.values.aiContextSize > 0 ? settings.values.aiContextSize : nil
    }

    /// Moteur choisi pour cet usage ; "" = le même que le chat.
    func selectedID(for use: AIUse) -> String {
        use == .chat ? selectedID : settings.values.aiUseProviderIDs[use.rawValue] ?? ""
    }

    /// Change le moteur principal et l'enregistre.
    func select(_ id: String) {
        settings.values.aiProviderID = id
        applyProviders()
    }

    /// Change le moteur d'un usage ; "" = le même que le chat.
    func select(_ id: String, for use: AIUse) {
        guard use != .chat else { return select(id) }
        settings.values.aiUseProviderIDs[use.rawValue] = id.isEmpty ? nil : id
        applyProviders()
    }

    /// Change la taille de contexte des modèles locaux (0 = automatique).
    func setContextSize(_ size: Int) {
        settings.values.aiContextSize = max(0, size)
        applyProviders()
    }

    /// Applique les réglages au chat. Un modèle disparu redevient Apple Intelligence (ou le chat),
    /// et la mémoire d'un modèle local plus utilisé est libérée.
    func applyProviders() {
        let context = contextSetting
        let main = ProviderChoice.provider(for: settings.values.aiProviderID, library: library, contextSize: context)
        if main.id != settings.values.aiProviderID { settings.values.aiProviderID = main.id }
        chat.use(main)
        var overrides = settings.values.aiUseProviderIDs
        for use in Self.separateUses {
            guard let id = overrides[use.rawValue] else {
                chat.use(nil, for: use)
                continue
            }
            let provider = ProviderChoice.provider(for: id, library: library, contextSize: context)
            if provider.id != id { overrides[use.rawValue] = nil } // modèle supprimé
            // Même moteur que le chat : on partage le sien (un seul modèle en mémoire).
            chat.use(provider.id == id && id != main.id ? provider : nil, for: use)
        }
        if overrides != settings.values.aiUseProviderIDs { settings.values.aiUseProviderIDs = overrides }
        let kept = Set(chat.activeProviders.compactMap { ($0 as? LlamaProvider)?.configuration })
        LlamaRuntime.unload(keeping: kept)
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
