public import AIEngine
public import LocalModels

/// Traduit le moteur d'IA enregistré dans les réglages (un identifiant de fournisseur)
/// en fournisseur prêt à l'emploi.
public enum ProviderChoice {
    /// Identifiant d'Apple Intelligence (le moteur par défaut).
    public static let appleID = AppleIntelligenceProvider().id
    private static let llamaPrefix = "llama:"

    /// Identifiant à enregistrer pour un modèle local.
    public static func id(for model: InstalledModel) -> String { llamaPrefix + model.id }

    /// Nom du fichier GGUF visé par un identifiant, ou `nil` si ce n'est pas un modèle local.
    public static func modelFileName(in id: String) -> String? {
        guard id.hasPrefix(llamaPrefix) else { return nil }
        let name = String(id.dropFirst(llamaPrefix.count))
        return name.isEmpty ? nil : name
    }

    /// Fournisseur local pour cet identifiant, si le modèle est (encore) installé.
    /// `contextSize` : fenêtre voulue ; `nil` = automatique.
    public static func localProvider(for id: String, library: ModelLibrary = .shared,
                                     contextSize: Int? = nil) -> LlamaProvider? {
        guard let name = modelFileName(in: id),
              let model = library.model(named: name), model.format == .gguf else { return nil }
        return LlamaProvider(model: model, contextSize: contextSize)
    }

    /// Fournisseur pour cet identifiant ; Apple Intelligence si le modèle a disparu.
    public static func provider(for id: String, library: ModelLibrary = .shared,
                                contextSize: Int? = nil) -> any AIProvider {
        localProvider(for: id, library: library, contextSize: contextSize) ?? AppleIntelligenceProvider()
    }
}
