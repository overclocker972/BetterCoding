public import Foundation

/// Une demande envoyée à un modèle d'IA.
///
/// Chaque demande est autonome : les consignes, l'historique utile et le code sont
/// déjà assemblés (voir `PromptBuilder`) pour tenir dans la fenêtre de contexte.
public struct AIRequest: Sendable, Equatable {
    /// Consignes système (rôle de l'assistant, niveau, langue, format attendu).
    public var instructions: String
    /// Message envoyé au modèle (historique résumé + contexte + question).
    public var prompt: String
    /// Racine du projet : les outils de lecture n'en sortent jamais. `nil` = pas d'outils.
    public var projectRoot: URL?
    /// Créativité (0 = déterministe). `nil` = valeur du modèle.
    public var temperature: Double?
    /// Longueur maximale de la réponse, en jetons.
    public var maximumResponseTokens: Int?

    public init(
        instructions: String,
        prompt: String,
        projectRoot: URL? = nil,
        temperature: Double? = nil,
        maximumResponseTokens: Int? = nil
    ) {
        self.instructions = instructions
        self.prompt = prompt
        self.projectRoot = projectRoot
        self.temperature = temperature
        self.maximumResponseTokens = maximumResponseTokens
    }
}

/// État d'un fournisseur d'IA.
public enum AIAvailability: Equatable, Sendable {
    case available
    /// Indisponible ; la clé de traduction explique pourquoi.
    case unavailable(reasonKey: String)

    public var isAvailable: Bool { self == .available }
}

/// Erreurs communes à tous les fournisseurs.
public enum AIProviderError: Error, Equatable, Sendable {
    /// Le modèle n'est pas prêt (désactivé, en téléchargement, non compatible…).
    case unavailable(reasonKey: String)
    /// La demande dépasse la fenêtre de contexte du modèle.
    case contextTooLarge
    /// Le modèle a refusé de répondre (filtre de sécurité).
    case refused
    /// La langue de la demande n'est pas prise en charge.
    case unsupportedLanguage
    /// Autre erreur, avec son message.
    case other(String)
}

/// Un moteur d'IA : Apple Intelligence, un modèle local (llama.cpp, MLX) ou le serveur
/// compatible OpenAI choisi par l'utilisateur (Ollama, LM Studio, llama-server, API).
///
/// Tout reste sur la machine, sauf si l'utilisateur choisit lui-même un serveur distant.
public protocol AIProvider: Sendable {
    /// Identifiant stable (enregistré dans les réglages).
    var id: String { get }
    /// Nom affiché.
    var displayName: String { get }
    /// Taille de la fenêtre de contexte, en jetons.
    var contextSize: Int { get }
    /// Le modèle peut-il répondre maintenant ?
    func availability() -> AIAvailability
    /// Génère une réponse en flux.
    ///
    /// Chaque élément est le **texte complet produit jusqu'ici** (et non un morceau) :
    /// l'interface remplace simplement le message affiché. Annuler la tâche qui lit le
    /// flux arrête la génération.
    func stream(_ request: AIRequest) -> AsyncThrowingStream<String, any Error>
}

extension AIProvider {
    /// Réponse complète, sans flux.
    public func respond(_ request: AIRequest) async throws -> String {
        var last = ""
        for try await text in stream(request) {
            last = text
        }
        return last
    }
}

/// Estimation grossière du nombre de jetons : environ 1 jeton pour 4 caractères
/// (un peu plus pour le code, riche en symboles). Suffisant pour tenir un budget.
public enum TokenEstimator {
    public static func estimate(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var symbols = 0
        var characters = 0
        for scalar in text.unicodeScalars {
            characters += 1
            if !CharacterSet.alphanumerics.contains(scalar) && scalar != " " {
                symbols += 1
            }
        }
        // Les symboles comptent souvent pour un jeton chacun ; le reste, ~4 caractères.
        let words = Double(characters - symbols) / 4.0
        return max(1, Int((words + Double(symbols) * 0.6).rounded(.up)))
    }
}
