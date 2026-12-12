public import Foundation

/// Un modèle MLX à télécharger (dossier `mlx-community` sur Hugging Face, déjà quantifié en 4 bits).
public struct MLXCatalogModel: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    /// Dépôt Hugging Face, par exemple `mlx-community/Qwen2.5-Coder-1.5B-Instruct-4bit`.
    public let repository: String
    /// Taille approximative du dossier, en octets.
    public let approximateSize: Int64
    /// Clé de traduction de la courte description.
    public let summaryKey: String

    public init(id: String, name: String, repository: String, approximateSize: Int64, summaryKey: String) {
        self.id = id
        self.name = name
        self.repository = repository
        self.approximateSize = approximateSize
        self.summaryKey = summaryKey
    }

    /// Nom du dossier dans la bibliothèque : la fin du nom du dépôt.
    public var folderName: String { (repository as NSString).lastPathComponent }

    /// Liste des fichiers du dépôt (API Hugging Face).
    public var treeURL: URL {
        URL(string: "https://huggingface.co/api/models/\(repository)/tree/main")!
    }

    /// Adresse d'un fichier du dépôt.
    public func fileURL(_ path: String) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/main/")!.appending(path: path)
    }
}

/// Modèles MLX proposés (ils tournent avec le moteur MLX, à installer dans les Réglages).
public enum MLXCatalog {
    public static let models: [MLXCatalogModel] = [
        MLXCatalogModel(id: "mlx-qwen2.5-coder-1.5b", name: "Qwen2.5-Coder 1.5B (MLX)",
                        repository: "mlx-community/Qwen2.5-Coder-1.5B-Instruct-4bit",
                        approximateSize: 880_000_000, summaryKey: "models.summary.fast"),
        MLXCatalogModel(id: "mlx-qwen2.5-coder-3b", name: "Qwen2.5-Coder 3B (MLX)",
                        repository: "mlx-community/Qwen2.5-Coder-3B-Instruct-4bit",
                        approximateSize: 1_750_000_000, summaryKey: "models.summary.balanced"),
        MLXCatalogModel(id: "mlx-qwen2.5-coder-7b", name: "Qwen2.5-Coder 7B (MLX)",
                        repository: "mlx-community/Qwen2.5-Coder-7B-Instruct-4bit",
                        approximateSize: 4_300_000_000, summaryKey: "models.summary.best"),
        MLXCatalogModel(id: "mlx-llama-3.2-3b", name: "Llama 3.2 3B (MLX)",
                        repository: "mlx-community/Llama-3.2-3B-Instruct-4bit",
                        approximateSize: 1_830_000_000, summaryKey: "models.summary.general"),
    ]

    /// Modèle du catalogue rangé dans ce dossier.
    public static func model(forFolder folder: String) -> MLXCatalogModel? {
        models.first { $0.folderName == folder }
    }

    /// Fichiers utiles d'un dépôt : configuration, poids et tokenizer (pas le README ni .gitattributes).
    public static func neededFiles(_ files: [(path: String, size: Int64)]) -> [(path: String, size: Int64)] {
        files.filter { file in
            let name = file.path
            guard !name.contains("/"), !name.hasPrefix(".") else { return false }
            return name.hasSuffix(".json") || name.hasSuffix(".safetensors")
                || name.hasSuffix(".txt") || name.hasSuffix(".model") || name.hasSuffix(".tiktoken")
        }
    }
}

/// Télécharge un modèle MLX (plusieurs fichiers) dans la bibliothèque.
///
/// Les fichiers arrivent dans un dossier caché `.<nom>.download` (chacun avec reprise grâce à
/// `ModelDownloader`). Le dossier n'est renommé qu'une fois tous les fichiers reçus.
public struct MLXDownloader: Sendable {
    public let library: ModelLibrary
    private let makeConfiguration: @Sendable () -> URLSessionConfiguration

    public init(library: ModelLibrary = .shared,
                configuration: @escaping @Sendable () -> URLSessionConfiguration = { .default }) {
        self.library = library
        self.makeConfiguration = configuration
    }

    /// Dossier temporaire d'un téléchargement.
    public func stagingURL(for model: MLXCatalogModel) -> URL {
        library.directory.appending(path: "." + model.folderName + ".download", directoryHint: .isDirectory)
    }

    /// Octets déjà reçus lors d'un essai précédent.
    public func partialSize(for model: MLXCatalogModel) -> Int64 {
        ModelLibrary.size(of: stagingURL(for: model))
    }

    /// Oublie un téléchargement interrompu.
    public func discardPartial(for model: MLXCatalogModel) {
        try? FileManager.default.removeItem(at: stagingURL(for: model))
    }

    /// Télécharge tous les fichiers du modèle. Arrêter d'écouter annule (les fichiers reçus restent).
    public func download(_ model: MLXCatalogModel) -> AsyncThrowingStream<DownloadEvent, any Error> {
        let library = library
        let staging = stagingURL(for: model)
        let target = library.directory.appending(path: model.folderName, directoryHint: .isDirectory)
        let configuration = makeConfiguration
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let fileManager = FileManager.default
                    guard !fileManager.fileExists(atPath: target.path) else {
                        throw DownloadError.alreadyInstalled(model.folderName)
                    }
                    let files = MLXCatalog.neededFiles(try await Self.listFiles(model, configuration: configuration()))
                    guard files.contains(where: { $0.path.hasSuffix(".safetensors") }),
                          files.contains(where: { $0.path == "config.json" }) else {
                        throw DownloadError.notAModel
                    }
                    try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
                    let total = files.reduce(0) { $0 + $1.size }
                    let downloader = ModelDownloader(library: ModelLibrary(directory: staging),
                                                     checksGGUF: false, configuration: configuration)
                    var done: Int64 = 0
                    for file in files {
                        try Task.checkCancellation()
                        let destination = staging.appending(path: file.path)
                        if ModelLibrary.size(of: destination) == file.size, file.size > 0 {
                            done += file.size
                            continue
                        }
                        try? fileManager.removeItem(at: destination)
                        for try await event in downloader.download(from: model.fileURL(file.path), fileName: file.path) {
                            if case .progress(let received, _) = event {
                                continuation.yield(.progress(received: done + received, total: total))
                            }
                        }
                        done += file.size
                        continuation.yield(.progress(received: done, total: total))
                    }
                    try fileManager.moveItem(at: staging, to: target)
                    continuation.yield(.finished(InstalledModel(url: target.standardizedFileURL, format: .mlx,
                                                                sizeOnDisk: ModelLibrary.size(of: target))))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Liste des fichiers du dépôt, avec leur taille.
    static func listFiles(_ model: MLXCatalogModel,
                          configuration: URLSessionConfiguration) async throws -> [(path: String, size: Int64)] {
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: model.treeURL)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status == 200 else { throw DownloadError.httpStatus(status) }
        return try parseTree(data)
    }

    /// Lit la réponse de `/api/models/<dépôt>/tree/main`.
    public static func parseTree(_ data: Data) throws -> [(path: String, size: Int64)] {
        struct Entry: Decodable {
            let type: String
            let path: String
            let size: Int64?
        }
        return try JSONDecoder().decode([Entry].self, from: data)
            .filter { $0.type == "file" }
            .map { ($0.path, $0.size ?? 0) }
    }
}
