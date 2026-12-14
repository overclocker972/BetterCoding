public import Foundation

/// Ce que l'on cherche dans l'éditeur (barre ⌘F).
public struct TextSearchQuery: Equatable, Sendable {
    public var pattern: String
    /// Le motif est une expression régulière (sinon texte exact).
    public var isRegex: Bool
    /// Respecter majuscules / minuscules.
    public var caseSensitive: Bool
    /// Mot entier seulement (pas au milieu d'un identifiant).
    public var wholeWord: Bool

    public init(pattern: String, isRegex: Bool = false, caseSensitive: Bool = false, wholeWord: Bool = false) {
        self.pattern = pattern
        self.isRegex = isRegex
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
    }
}

/// Recherche et remplacement dans un texte (plages UTF-16, comme NSTextView).
///
/// Tout passe par `NSRegularExpression` : un texte exact est échappé, « mot
/// entier » ajoute des bornes qui marchent aussi autour de signes (`foo(`).
/// En mode regex, le remplacement accepte `$1`, `$0`, `\n` et `\t`.
public struct TextSearch: Sendable {
    /// Au-delà, on s'arrête (fichier énorme, motif trop large).
    public static let maxMatches = 10_000

    public let query: TextSearchQuery
    private let regex: NSRegularExpression

    /// nil si le motif est vide ; lève `TextSearchError.invalidPattern` si la regex est fausse.
    public init?(_ query: TextSearchQuery) throws {
        guard !query.pattern.isEmpty else { return nil }
        self.query = query
        var pattern = query.isRegex ? query.pattern : NSRegularExpression.escapedPattern(for: query.pattern)
        if query.wholeWord {
            pattern = "(?<![\\p{L}\\p{N}_])(?:\(pattern))(?![\\p{L}\\p{N}_])"
        }
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if !query.caseSensitive { options.insert(.caseInsensitive) }
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            throw TextSearchError.invalidPattern(query.pattern)
        }
    }

    /// Plages trouvées, dans l'ordre (les correspondances vides sont ignorées).
    public func matches(in text: String, limit: Int = TextSearch.maxMatches) -> [NSRange] {
        results(in: text, limit: limit).map(\.range)
    }

    /// Texte qui remplacera la correspondance `match` (nil si ce n'en est plus une).
    public func replacement(for match: NSRange, in text: String, template: String) -> String? {
        let ns = text as NSString
        guard NSMaxRange(match) <= ns.length,
              let result = regex.firstMatch(
                in: text, options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds],
                range: NSRange(location: match.location, length: ns.length - match.location)
              ),
              result.range == match else { return nil }
        return replacement(for: result, in: text, template: template)
    }

    /// Toutes les modifications d'un « Tout remplacer » (plage d'origine → nouveau texte).
    public func replaceAllEdits(in text: String, template: String) -> [(range: NSRange, text: String)] {
        results(in: text, limit: .max).map { ($0.range, replacement(for: $0, in: text, template: template)) }
    }

    /// Le texte après « Tout remplacer », et le nombre de remplacements.
    public func replacingAll(in text: String, template: String) -> (text: String, count: Int) {
        let edits = replaceAllEdits(in: text, template: template)
        let result = NSMutableString(string: text)
        for edit in edits.reversed() { result.replaceCharacters(in: edit.range, with: edit.text) }
        return (result as String, edits.count)
    }

    // MARK: Interne

    private func results(in text: String, limit: Int) -> [NSTextCheckingResult] {
        var found: [NSTextCheckingResult] = []
        let whole = NSRange(location: 0, length: (text as NSString).length)
        regex.enumerateMatches(in: text, options: [], range: whole) { result, _, stop in
            guard let result, result.range.length > 0 else { return }
            found.append(result)
            if found.count >= limit { stop.pointee = true }
        }
        return found
    }

    private func replacement(for result: NSTextCheckingResult, in text: String, template: String) -> String {
        guard query.isRegex else { return template }
        return regex.replacementString(for: result, in: text, offset: 0, template: Self.expandEscapes(template))
    }

    /// `\n` → retour à la ligne, `\t` → tabulation ; le reste (`\\`, `\$`, `$1`) est laissé
    /// à NSRegularExpression.
    static func expandEscapes(_ template: String) -> String {
        var output = ""
        var iterator = template.makeIterator()
        while let character = iterator.next() {
            guard character == "\\" else { output.append(character); continue }
            switch iterator.next() {
            case "n": output.append("\n")
            case "t": output.append("\t")
            case let next?: output.append("\\"); output.append(next)
            case nil: output.append("\\\\")
            }
        }
        return output
    }
}

public enum TextSearchError: Error, Equatable {
    case invalidPattern(String)
}
