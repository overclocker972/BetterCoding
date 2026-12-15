public import AIEngine
public import LocalModels
public import Core

/// Traduit le moteur d'IA enregistré dans les réglages (un identifiant de fournisseur)
/// en fournisseur prêt à l'emploi.
public enum ProviderChoice {
    /// Identifiant d'Apple Intelligence (le moteur par défaut).
    public static let appleID = AppleIntelligenceProvider().id
    private static let llamaPrefix = "llama:"
    private static let mlxPrefix = "mlx:"

    /// Identifiant à enregistrer pour un modèle local.
    public static func id(for model: InstalledModel) -> String {
        (model.format == .mlx ? mlxPrefix : llamaPrefix) + model.id
    }

    /// Nom du fichier (GGUF) ou du dossier (MLX) visé par un identifiant,
    /// ou `nil` si ce n'est pas un modèle local.
    public static func modelFileName(in id: String) -> String? {
        guard let prefix = [llamaPrefix, mlxPrefix].first(where: id.hasPrefix) else { return nil }
        let name = String(id.dropFirst(prefix.count))
        return name.isEmpty ? nil : name
    }

    /// Fournisseur local pour cet identifiant, si le modèle est (encore) installé.
    /// `contextSize` : fenêtre voulue ; `nil` = automatique.
    public static func localProvider(for id: String, library: ModelLibrary = .shared,
                                     contextSize: Int? = nil) -> (any AIProvider)? {
        guard let name = modelFileName(in: id), let model = library.model(named: name) else { return nil }
        switch model.format {
        case .gguf where id.hasPrefix(llamaPrefix): return LlamaProvider(model: model, contextSize: contextSize)
        case .mlx where id.hasPrefix(mlxPrefix): return MLXProvider(model: model, contextSize: contextSize)
        default: return nil
        }
    }

    /// Fournisseur d'un serveur d'IA ajouté par l'utilisateur, s'il existe (encore).
    /// `apiKey` lit la clé du serveur (par défaut : dans le Trousseau).
    public static func serverProvider(for id: String, servers: [AIServer],
                                      apiKey: (String) -> String? = APIKeyStore.key(for:)) -> (any AIProvider)? {
        guard let serverID = AIServer.serverID(in: id),
              let server = servers.first(where: { $0.id == serverID }) else { return nil }
        return OpenAICompatibleProvider(server: server, apiKey: apiKey(server.id))
    }

    /// Fournisseur pour cet identifiant ; Apple Intelligence si le modèle ou le serveur a disparu.
    public static func provider(for id: String, library: ModelLibrary = .shared,
                                contextSize: Int? = nil, servers: [AIServer] = [],
                                apiKey: (String) -> String? = APIKeyStore.key(for:)) -> any AIProvider {
        serverProvider(for: id, servers: servers, apiKey: apiKey)
            ?? localProvider(for: id, library: library, contextSize: contextSize)
            ?? AppleIntelligenceProvider()
    }
}
