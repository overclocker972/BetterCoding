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

// MARK: Survol

/// Texte affiché au survol d'un symbole (`textDocument/hover`).
public enum LSPHover {
    /// Lit `MarkupContent`, `MarkedString` (chaîne ou {language, value}) ou une liste de `MarkedString`.
    /// Renvoie nil si le serveur n'a rien à dire.
    public static func text(from result: JSON?) -> String? {
        guard let result, !result.isNull else { return nil }
        let text = render(result["contents"] ?? .null).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func render(_ contents: JSON) -> String {
        if let string = contents.stringValue { return string }
        if let items = contents.arrayValue {
            return items.map(render).filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        if let value = contents["value"]?.stringValue {
            // MarkedString {language, value} : affiché comme du code.
            if let language = contents["language"]?.stringValue {
                return "```\(language)\n\(value)\n```"
            }
            return value
        }
        return ""
    }
}

// MARK: Renommage

/// Remplacement d'une plage par un texte.
public struct LSPTextEdit: Sendable, Hashable {
    public var range: LSPRange
    public var newText: String
    public init(range: LSPRange, newText: String) {
        self.range = range
        self.newText = newText
    }

    init?(json: JSON) {
        guard let range = LSPRange(json: json["range"]), let newText = json["newText"]?.stringValue else { return nil }
        self.init(range: range, newText: newText)
    }

    /// Applique des remplacements (positions du texte d'origine, colonnes UTF-16).
    /// Les remplacements sont faits de la fin vers le début pour que les positions restent justes.
    public static func apply(_ edits: [LSPTextEdit], to text: String) -> String {
        let string = NSMutableString(string: text)
        let lineStarts = lineStartOffsets(of: string)
        func offset(_ position: LSPPosition) -> Int {
            guard position.line < lineStarts.count else { return string.length }
            let start = lineStarts[max(0, position.line)]
            // Fin du contenu de la ligne, saut de ligne exclu (\n, \r ou \r\n).
            var end = position.line + 1 < lineStarts.count ? lineStarts[position.line + 1] : string.length
            if end > start, string.character(at: end - 1) == 0x0A { end -= 1 }
            if end > start, string.character(at: end - 1) == 0x0D { end -= 1 }
            return min(start + max(0, position.character), end)
        }
        let ranges = edits.map { edit -> (NSRange, String) in
            let start = offset(edit.range.start)
            let end = max(start, offset(edit.range.end))
            return (NSRange(location: start, length: end - start), edit.newText)
        }
        for (range, newText) in ranges.sorted(by: { $0.0.location > $1.0.location }) {
            string.replaceCharacters(in: range, with: newText)
        }
        return string as String
    }

    private static func lineStartOffsets(of string: NSString) -> [Int] {
        var starts = [0]
        var index = 0
        while index < string.length {
            let unit = string.character(at: index)
            if unit == 0x0A {
                starts.append(index + 1)
            } else if unit == 0x0D {
                if index + 1 < string.length, string.character(at: index + 1) == 0x0A { index += 1 }
                starts.append(index + 1)
            }
            index += 1
        }
        return starts
    }
}

/// Modifications à faire dans plusieurs fichiers (réponse de `textDocument/rename`).
public struct LSPWorkspaceEdit: Sendable, Hashable {
    public var changes: [URL: [LSPTextEdit]]
    public init(changes: [URL: [LSPTextEdit]]) {
        self.changes = changes
    }

    /// Accepte `changes` ({uri: [TextEdit]}) et `documentChanges` ([TextDocumentEdit]).
    /// Les créations / renommages / suppressions de fichiers sont ignorés.
    init?(json: JSON?) {
        guard let json, !json.isNull else { return nil }
        var changes: [URL: [LSPTextEdit]] = [:]
        if let documentChanges = json["documentChanges"]?.arrayValue {
            for change in documentChanges {
                guard let uri = change["textDocument"]?["uri"]?.stringValue, let url = URL(string: uri),
                      let edits = change["edits"]?.arrayValue else { continue }
                changes[url, default: []] += edits.compactMap(LSPTextEdit.init(json:))
            }
        } else if case .object(let byURI)? = json["changes"] {
            for (uri, edits) in byURI {
                guard let url = URL(string: uri) else { continue }
                changes[url, default: []] += edits.arrayValue?.compactMap(LSPTextEdit.init(json:)) ?? []
            }
        }
        changes = changes.filter { !$0.value.isEmpty }
        self.init(changes: changes)
    }
}
