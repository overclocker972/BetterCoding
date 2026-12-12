public import Foundation

/// Position LSP : ligne et colonne comptées à partir de 0, colonne en unités UTF-16 (comme NSString).
public struct LSPPosition: Sendable, Hashable, Codable {
    public var line: Int
    public var character: Int
    public init(line: Int, character: Int) {
        self.line = line
        self.character = character
    }

    init?(json: JSON?) {
        guard let line = json?["line"]?.intValue, let character = json?["character"]?.intValue else { return nil }
        self.init(line: line, character: character)
    }

    var json: JSON { ["line": .number(Double(line)), "character": .number(Double(character))] }
}

public struct LSPRange: Sendable, Hashable, Codable {
    public var start: LSPPosition
    public var end: LSPPosition
    public init(start: LSPPosition, end: LSPPosition) {
        self.start = start
        self.end = end
    }

    init?(json: JSON?) {
        guard let start = LSPPosition(json: json?["start"]), let end = LSPPosition(json: json?["end"]) else { return nil }
        self.init(start: start, end: end)
    }
}

/// Erreur, avertissement… signalé par le serveur de langage.
public struct LSPDiagnostic: Sendable, Hashable, Identifiable {
    public enum Severity: Int, Sendable, Hashable, Comparable {
        case error = 1, warning, information, hint
        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public var range: LSPRange
    public var severity: Severity
    public var message: String
    public var source: String?

    public var id: String { "\(range.start.line):\(range.start.character)-\(range.end.line):\(range.end.character) \(message)" }

    public init(range: LSPRange, severity: Severity, message: String, source: String? = nil) {
        self.range = range
        self.severity = severity
        self.message = message
        self.source = source
    }

    init?(json: JSON) {
        guard let range = LSPRange(json: json["range"]), let message = json["message"]?.stringValue else { return nil }
        let severity = json["severity"]?.intValue.flatMap(Severity.init(rawValue:)) ?? .error
        self.init(range: range, severity: severity, message: message, source: json["source"]?.stringValue)
    }
}

/// Emplacement dans un fichier (réponse de « aller à la définition »).
public struct LSPLocation: Sendable, Hashable {
    public var url: URL
    public var range: LSPRange
    public init(url: URL, range: LSPRange) {
        self.url = url
        self.range = range
    }

    /// Accepte `Location` ({uri, range}) et `LocationLink` ({targetUri, targetSelectionRange…}).
    init?(json: JSON) {
        if let uri = json["uri"]?.stringValue, let url = URL(string: uri), let range = LSPRange(json: json["range"]) {
            self.init(url: url, range: range)
        } else if let uri = json["targetUri"]?.stringValue, let url = URL(string: uri),
                  let range = LSPRange(json: json["targetSelectionRange"]) ?? LSPRange(json: json["targetRange"]) {
            self.init(url: url, range: range)
        } else {
            return nil
        }
    }

    /// Lit le résultat de `textDocument/definition` (null, un emplacement ou une liste).
    static func list(from result: JSON?) -> [LSPLocation] {
        guard let result, !result.isNull else { return [] }
        if let items = result.arrayValue { return items.compactMap(LSPLocation.init(json:)) }
        return LSPLocation(json: result).map { [$0] } ?? []
    }
}

extension LSPDiagnostic {
    /// Lit les paramètres de `textDocument/publishDiagnostics`.
    static func publication(from params: JSON?) -> (url: URL, diagnostics: [LSPDiagnostic])? {
        guard let uri = params?["uri"]?.stringValue, let url = URL(string: uri) else { return nil }
        let diagnostics = params?["diagnostics"]?.arrayValue?.compactMap(LSPDiagnostic.init(json:)) ?? []
        return (url, diagnostics)
    }
}
