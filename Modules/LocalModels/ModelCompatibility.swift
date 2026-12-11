import Foundation

/// Le modèle tient-il dans la mémoire de ce Mac ?
public enum ModelFit: Sendable, Equatable {
    /// Laisse largement de la place au reste (moins de 45 % de la RAM).
    case comfortable
    /// Fonctionne, mais le Mac risque de ralentir si beaucoup d'apps sont ouvertes.
    case tight
    /// Trop gros : le Mac va swapper fortement, à éviter.
    case tooLarge

    /// Clé de traduction du message affiché.
    public var messageKey: String {
        switch self {
        case .comfortable: "models.fit.comfortable"
        case .tight: "models.fit.tight"
        case .tooLarge: "models.fit.tooLarge"
        }
    }
}

/// Estimation de la mémoire nécessaire à un modèle et verdict pour la machine.
public enum ModelCompatibility {
    /// Mémoire vive de ce Mac, en octets.
    public static var physicalMemory: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    /// Mémoire estimée pendant l'utilisation : les poids (≈ taille du fichier), le cache
    /// de contexte (≈ 0,25 Go par tranche de 4 096 jetons pour un petit modèle, plus
    /// pour un gros) et ~300 Mo de tampons de calcul.
    public static func estimatedMemory(fileSize: Int64, contextSize: Int) -> Int64 {
        let gigabyte = 1_073_741_824.0
        let weights = Double(fileSize)
        // Les gros modèles ont plus de couches : le cache grandit avec eux.
        let scale = max(1.0, weights / (2.0 * gigabyte))
        let cache = Double(max(contextSize, 512)) / 4096.0 * 0.25 * gigabyte * scale
        let buffers = 0.3 * gigabyte
        return Int64(weights + cache + buffers)
    }

    /// Verdict pour une quantité de mémoire donnée. macOS et les autres apps gardent
    /// environ un tiers de la RAM : au-delà de 65 %, le Mac swappe.
    public static func fit(memory: Int64, physicalMemory: Int64 = physicalMemory) -> ModelFit {
        let ratio = Double(memory) / Double(max(physicalMemory, 1))
        if ratio <= 0.45 { return .comfortable }
        if ratio <= 0.65 { return .tight }
        return .tooLarge
    }

    /// Meilleure quantization qui reste confortable sur cette machine (sinon la plus légère).
    public static func recommendedQuantization(for model: CatalogModel,
                                               physicalMemory: Int64 = physicalMemory) -> Quantization {
        let candidates = Quantization.allCases.sorted().reversed()
        for quantization in candidates {
            let memory = estimatedMemory(fileSize: model.estimatedFileSize(quantization), contextSize: model.contextSize)
            if fit(memory: memory, physicalMemory: physicalMemory) == .comfortable { return quantization }
        }
        return Quantization.allCases.sorted().first ?? .q4KM
    }

    /// Taille lisible (« 1,9 Go »).
    public static func format(bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}
