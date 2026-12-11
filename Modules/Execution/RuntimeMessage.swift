/// Messages envoyés par le runtime Python sur le canal de protocole (JSON, une ligne par message).
public enum RuntimeMessage: Sendable, Equatable, Decodable {
    case syntaxError(SourceError)
    case exception(RuntimeException)
    case image(RenderedImage)
    case turtle(svg: String)
    case variables([VariableSnapshot])
    /// Valeurs affichées en bout de ligne dans l'éditeur (dernière valeur + nombre de passages).
    case inlineValues([InlineValue], truncated: Bool)
    case blocked(action: String, detail: String)
    case done(durationMilliseconds: Double)
    case unknown(type: String)

    private enum CodingKeys: String, CodingKey {
        case type, line, column, message, name, traceback, format, data, source, svg, items, action, detail, truncated
        case durationMs = "duration_ms"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "syntax_error":
            self = .syntaxError(SourceError(
                line: try c.decodeIfPresent(Int.self, forKey: .line),
                column: try c.decodeIfPresent(Int.self, forKey: .column),
                message: try c.decode(String.self, forKey: .message)
            ))
        case "exception":
            self = .exception(RuntimeException(
                name: try c.decode(String.self, forKey: .name),
                message: try c.decode(String.self, forKey: .message),
                line: try c.decodeIfPresent(Int.self, forKey: .line),
                traceback: try c.decodeIfPresent(String.self, forKey: .traceback) ?? ""
            ))
        case "image":
            self = .image(RenderedImage(
                format: try c.decode(String.self, forKey: .format),
                data: try c.decode(String.self, forKey: .data),
                source: try c.decodeIfPresent(String.self, forKey: .source) ?? ""
            ))
        case "turtle":
            self = .turtle(svg: try c.decode(String.self, forKey: .svg))
        case "variables":
            self = .variables(try c.decode([VariableSnapshot].self, forKey: .items))
        case "inline_values":
            self = .inlineValues(
                try c.decode([InlineValue].self, forKey: .items),
                truncated: try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
            )
        case "blocked":
            self = .blocked(
                action: try c.decode(String.self, forKey: .action),
                detail: try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
            )
        case "done":
            self = .done(durationMilliseconds: try c.decodeIfPresent(Double.self, forKey: .durationMs) ?? 0)
        default:
            self = .unknown(type: type)
        }
    }
}

/// Erreur de syntaxe localisée dans le code.
public struct SourceError: Sendable, Equatable {
    public var line: Int?
    public var column: Int?
    public var message: String
    public init(line: Int?, column: Int?, message: String) {
        self.line = line
        self.column = column
        self.message = message
    }
}

/// Exception levée pendant l'exécution.
public struct RuntimeException: Sendable, Equatable {
    public var name: String
    public var message: String
    public var line: Int?
    public var traceback: String
}

/// Image produite par le code (figure matplotlib…). `data` = SVG texte ou PNG base64.
public struct RenderedImage: Sendable, Equatable {
    public var format: String
    public var data: String
    public var source: String
}

/// Valeur d'une variable globale à la fin de l'exécution.
public struct VariableSnapshot: Sendable, Equatable, Decodable, Identifiable {
    public var name: String
    public var type: String
    public var repr: String
    public var id: String { name }
}

/// Valeur affichée à la fin d'une ligne de code (ex. `x = 42`, exécutée `hits` fois).
public struct InlineValue: Sendable, Equatable, Decodable, Hashable {
    /// Ligne (1 = première ligne du fichier).
    public var line: Int
    public var text: String
    public var hits: Int
    public init(line: Int, text: String, hits: Int) {
        self.line = line
        self.text = text
        self.hits = hits
    }
}
