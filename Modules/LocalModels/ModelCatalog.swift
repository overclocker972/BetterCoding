public import Foundation

/// Niveau de compression d'un modèle GGUF (nombre de bits par poids).
///
/// Plus le chiffre est petit, plus le fichier est léger et rapide, au prix d'un peu
/// de qualité. `Q4_K_M` est le bon compromis sur un Mac de 8 à 16 Go.
public enum Quantization: String, CaseIterable, Codable, Sendable, Comparable {
    case q4KM = "Q4_K_M"
    case q5KM = "Q5_K_M"
    case q8 = "Q8_0"

    /// Bits par poids, en moyenne (sert à estimer la taille du fichier).
    public var bitsPerWeight: Double {
        switch self {
        case .q4KM: 4.85
        case .q5KM: 5.69
        case .q8: 8.5
        }
    }

    /// Retrouve la quantization dans un nom de fichier (`…-Q4_K_M.gguf`).
    public static func detect(in fileName: String) -> Quantization? {
        let upper = fileName.uppercased()
        return allCases.first { upper.contains($0.rawValue) }
    }

    public static func < (lhs: Quantization, rhs: Quantization) -> Bool {
        lhs.bitsPerWeight < rhs.bitsPerWeight
    }
}

/// Un modèle conseillé, téléchargeable depuis Hugging Face.
public struct CatalogModel: Identifiable, Sendable, Equatable {
    /// Identifiant stable (`qwen2.5-coder-3b`).
    public let id: String
    /// Nom affiché.
    public let name: String
    /// Dépôt Hugging Face (`bartowski/Qwen2.5-Coder-3B-Instruct-GGUF`).
    public let repository: String
    /// Début du nom des fichiers ; la quantization et `.gguf` complètent le nom.
    public let filePrefix: String
    /// Nombre de paramètres, en milliards.
    public let billionsOfParameters: Double
    /// Fenêtre de contexte conseillée, en jetons.
    public let contextSize: Int
    /// Clé de traduction : à quoi sert ce modèle.
    public let summaryKey: String
    /// Modèle spécialisé dans le code ?
    public let isCodeModel: Bool

    public init(id: String, name: String, repository: String, filePrefix: String,
                billionsOfParameters: Double, contextSize: Int, summaryKey: String, isCodeModel: Bool) {
        self.id = id
        self.name = name
        self.repository = repository
        self.filePrefix = filePrefix
        self.billionsOfParameters = billionsOfParameters
        self.contextSize = contextSize
        self.summaryKey = summaryKey
        self.isCodeModel = isCodeModel
    }

    /// Nom du fichier pour une quantization donnée.
    public func fileName(_ quantization: Quantization) -> String {
        "\(filePrefix)-\(quantization.rawValue).gguf"
    }

    /// Adresse de téléchargement directe.
    public func downloadURL(_ quantization: Quantization) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/main/\(fileName(quantization))")!
    }

    /// Taille approximative du fichier, en octets.
    public func estimatedFileSize(_ quantization: Quantization) -> Int64 {
        Int64(billionsOfParameters * 1_000_000_000 * quantization.bitsPerWeight / 8)
    }
}

/// Modèles conseillés : petits, bons en code, sous licence libre.
public enum ModelCatalog {
    public static let models: [CatalogModel] = [
        CatalogModel(
            id: "qwen2.5-coder-1.5b", name: "Qwen2.5 Coder 1.5B",
            repository: "bartowski/Qwen2.5-Coder-1.5B-Instruct-GGUF",
            filePrefix: "Qwen2.5-Coder-1.5B-Instruct",
            billionsOfParameters: 1.54, contextSize: 8192,
            summaryKey: "models.summary.fast", isCodeModel: true
        ),
        CatalogModel(
            id: "qwen2.5-coder-3b", name: "Qwen2.5 Coder 3B",
            repository: "bartowski/Qwen2.5-Coder-3B-Instruct-GGUF",
            filePrefix: "Qwen2.5-Coder-3B-Instruct",
            billionsOfParameters: 3.09, contextSize: 8192,
            summaryKey: "models.summary.balanced", isCodeModel: true
        ),
        CatalogModel(
            id: "qwen2.5-coder-7b", name: "Qwen2.5 Coder 7B",
            repository: "bartowski/Qwen2.5-Coder-7B-Instruct-GGUF",
            filePrefix: "Qwen2.5-Coder-7B-Instruct",
            billionsOfParameters: 7.62, contextSize: 8192,
            summaryKey: "models.summary.best", isCodeModel: true
        ),
        CatalogModel(
            id: "llama-3.2-3b", name: "Llama 3.2 3B",
            repository: "bartowski/Llama-3.2-3B-Instruct-GGUF",
            filePrefix: "Llama-3.2-3B-Instruct",
            billionsOfParameters: 3.21, contextSize: 8192,
            summaryKey: "models.summary.general", isCodeModel: false
        ),
    ]

    /// Retrouve le modèle du catalogue correspondant à un fichier téléchargé.
    public static func model(forFileName fileName: String) -> CatalogModel? {
        models.first { model in Quantization.allCases.contains { model.fileName($0) == fileName } }
    }
}
