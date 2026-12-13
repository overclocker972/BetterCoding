/// Résultat agrégé d'une exécution, construit au fil des événements.
public struct PythonRunOutput: Sendable, Equatable {
    public var stdout = ""
    public var stderr = ""
    public var syntaxError: SourceError?
    public var exception: RuntimeException?
    public var images: [RenderedImage] = []
    public var turtleSVG: String?
    public var variables: [VariableSnapshot] = []
    /// Valeurs à afficher en bout de ligne dans l'éditeur.
    public var inlineValues: [InlineValue] = []
    /// `true` si l'enregistrement s'est arrêté avant la fin (trop de lignes exécutées).
    public var inlineValuesTruncated = false
    /// Actions bloquées par le mode sûr (sans doublons, dans l'ordre).
    public var blockedActions: [String] = []
    public var durationMilliseconds: Double?
    public var exit: PythonExit?
    /// Débogueur : dernière pause reçue (à effacer quand le programme repart).
    public var pause: DebugPause?
    /// Programme interactif : dernière image de l'écran du jeu.
    public var frame: LiveFrame?

    public init() {}

    public mutating func apply(_ event: PythonRunEvent) {
        switch event {
        case .stdout(let text): stdout += text
        case .stderr(let text): stderr += text
        case .finished(let exit): self.exit = exit
        case .message(let message):
            switch message {
            case .syntaxError(let error): syntaxError = error
            case .exception(let exception): self.exception = exception
            case .image(let image): images.append(image)
            case .turtle(let svg): turtleSVG = svg
            case .variables(let items): variables = items
            case .inlineValues(let items, let truncated):
                inlineValues = items
                inlineValuesTruncated = truncated
            case .blocked(let action, _):
                if !blockedActions.contains(action) { blockedActions.append(action) }
            case .done(let duration): durationMilliseconds = duration
            case .paused(let pause): self.pause = pause
            case .frame(let frame): self.frame = frame
            case .unknown: break
            }
        }
    }

    /// `true` si le code n'a même pas pu être compilé : on garde alors le dernier rendu valide.
    public var isSyntaxInvalid: Bool { syntaxError != nil }

    /// Message court décrivant un échec, ou `nil` si tout s'est bien passé.
    public var failureSummary: String? {
        if let syntaxError { return syntaxError.message }
        if let exception { return "\(exception.name) : \(exception.message)" }
        switch exit {
        case .timedOut?: return String(localized: "Temps maximal dépassé (boucle infinie ?)", bundle: .module)
        case .outputLimitExceeded?: return String(localized: "Sortie trop volumineuse : exécution arrêtée", bundle: .module)
        case .signaled(let signal)?: return String(localized: "Processus arrêté par le signal \(signal)", bundle: .module)
        case .failedToStart(let reason)?: return reason
        case .exited(let code)? where code != 0:
            return String(localized: "Terminé avec le code \(code)", bundle: .module)
        default: return nil
        }
    }

    /// Ligne du code concernée par l'erreur, si connue.
    public var failureLine: Int? { syntaxError?.line ?? exception?.line }
}
