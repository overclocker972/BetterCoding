public import Foundation

/// Serveur d'IA choisi par l'utilisateur, compatible avec l'API d'OpenAI
/// (Ollama, LM Studio, llama-server, vLLM, ou une API en ligne avec une clé).
///
/// La clé d'API n'est jamais stockée ici : elle va dans le Trousseau.
public struct AIServer: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    /// Nom affiché (vide = nom du modèle).
    public var name: String
    /// Adresse de base de l'API, par exemple `http://localhost:11434/v1`.
    public var baseURL: String
    /// Nom du modèle à utiliser sur ce serveur.
    public var model: String
    /// Fenêtre de contexte du modèle, en jetons.
    public var contextSize: Int

    public init(id: String = UUID().uuidString, name: String = "",
                baseURL: String = AIServer.ollamaURL, model: String = "", contextSize: Int = 8192) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.model = model
        self.contextSize = contextSize
    }

    public static let prefix = "server:"
    public static let ollamaURL = "http://localhost:11434/v1"
    public static let lmStudioURL = "http://localhost:1234/v1"
    public static let llamaServerURL = "http://localhost:8080/v1"

    /// Identifiant du fournisseur d'IA correspondant (`server:<id>`).
    public var providerID: String { Self.prefix + id }

    /// Identifiant du serveur contenu dans un identifiant de fournisseur.
    public static func serverID(in providerID: String) -> String? {
        providerID.hasPrefix(prefix) ? String(providerID.dropFirst(prefix.count)) : nil
    }

    /// Nom affiché dans les menus.
    public var displayName: String {
        let name = name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { return name }
        return model.isEmpty ? (host ?? baseURL) : model
    }

    /// Adresse normalisée (sans espace ni `/` final, sans `/chat/completions`).
    public var normalizedBase: URL? {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        for suffix in ["/chat/completions", "/completions", "/models"] where text.hasSuffix(suffix) {
            text.removeLast(suffix.count)
        }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    /// Adresse d'un point d'accès de l'API, par exemple `chat/completions`.
    public func endpoint(_ path: String) -> URL? {
        normalizedBase?.appending(path: path)
    }

    public var host: String? { normalizedBase?.host }

    /// Vrai si le serveur tourne sur ce Mac (le code ne quitte pas la machine).
    public var isLocal: Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }
}
