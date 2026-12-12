public import Foundation

/// Format d'un modèle installé.
public enum ModelFormat: String, Codable, Sendable {
    /// Un seul fichier `.gguf` (llama.cpp).
    case gguf
    /// Un dossier `config.json` + `*.safetensors` (MLX).
    case mlx
}

/// Un modèle présent sur le disque.
public struct InstalledModel: Identifiable, Sendable, Equatable, Hashable {
    /// Identifiant stable : le nom du fichier ou du dossier.
    public var id: String { url.lastPathComponent }
    public let url: URL
    public let format: ModelFormat
    /// Taille sur le disque, en octets.
    public let sizeOnDisk: Int64

    public init(url: URL, format: ModelFormat, sizeOnDisk: Int64) {
        self.url = url
        self.format = format
        self.sizeOnDisk = sizeOnDisk
    }

    /// Nom affiché : celui du catalogue s'il est connu, sinon le nom du fichier.
    public var displayName: String {
        if let model = ModelCatalog.model(forFileName: id) { return model.name }
        if let model = MLXCatalog.model(forFolder: id) { return model.name }
        return format == .mlx ? id : url.deletingPathExtension().lastPathComponent
    }

    public var quantization: Quantization? { Quantization.detect(in: id) }

    /// Modèle du catalogue d'origine, s'il en vient.
    public var catalogModel: CatalogModel? { ModelCatalog.model(forFileName: id) }
}

/// Dossier des modèles locaux : liste, import, suppression.
///
/// `~/Library/Application Support/BetterCoding/Models`. Les téléchargements en cours
/// portent l'extension `.part` et n'apparaissent pas dans la liste.
public struct ModelLibrary: Sendable {
    public let directory: URL

    public static let shared = ModelLibrary(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding/Models", directoryHint: .isDirectory)
    )

    public init(directory: URL) {
        self.directory = directory.standardizedFileURL
    }

    public enum Failure: Error, Equatable, Sendable {
        /// Ce n'est ni un fichier GGUF ni un dossier MLX.
        case notAModel
        /// Un modèle du même nom existe déjà.
        case alreadyInstalled(String)
    }

    /// Modèles installés, du plus léger au plus lourd.
    public func installed() -> [InstalledModel] {
        let fileManager = FileManager.default
        guard let items = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return items.compactMap { url in
            guard let format = Self.format(of: url) else { return nil }
            return InstalledModel(url: url.standardizedFileURL, format: format, sizeOnDisk: Self.size(of: url))
        }
        .sorted { ($0.sizeOnDisk, $0.id) < ($1.sizeOnDisk, $1.id) }
    }

    /// Modèle installé portant ce nom.
    public func model(named id: String) -> InstalledModel? {
        installed().first { $0.id == id }
    }

    /// Espace occupé par tous les modèles.
    public func totalSize() -> Int64 {
        installed().reduce(0) { $0 + $1.sizeOnDisk }
    }

    /// Copie un fichier GGUF ou un dossier MLX dans la bibliothèque.
    @discardableResult
    public func importModel(at source: URL) throws -> InstalledModel {
        guard let format = Self.format(of: source) else { throw Failure.notAModel }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appending(path: source.lastPathComponent)
        guard !fileManager.fileExists(atPath: target.path) else {
            throw Failure.alreadyInstalled(source.lastPathComponent)
        }
        try fileManager.copyItem(at: source, to: target)
        return InstalledModel(url: target, format: format, sizeOnDisk: Self.size(of: target))
    }

    /// Supprime un modèle (fichier ou dossier) de la bibliothèque.
    public func delete(_ model: InstalledModel) throws {
        let url = model.url.standardizedFileURL
        guard url.deletingLastPathComponent().path == directory.path else { return }
        try FileManager.default.removeItem(at: url)
    }

    // MARK: - Détection

    /// Format du modèle à cette adresse, ou `nil` si ce n'en est pas un.
    public static func format(of url: URL) -> ModelFormat? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue {
            return isMLXFolder(url) ? .mlx : nil
        }
        return isGGUF(url) ? .gguf : nil
    }

    /// Un fichier GGUF commence par les quatre octets « GGUF ».
    public static func isGGUF(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "gguf",
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let magic = (try? handle.read(upToCount: 4)) ?? Data()
        return magic == Data("GGUF".utf8)
    }

    /// Un dossier MLX contient `config.json` et au moins un `.safetensors`.
    public static func isMLXFolder(_ url: URL) -> Bool {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.appending(path: "config.json").path),
              let items = try? fileManager.contentsOfDirectory(atPath: url.path) else { return false }
        return items.contains { $0.hasSuffix(".safetensors") }
    }

    /// Taille d'un fichier, ou somme des fichiers d'un dossier.
    public static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        // Une URL garde en cache ses valeurs : on relit le disque à chaque fois.
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory != true { return Int64(values.fileSize ?? 0) }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }
}
