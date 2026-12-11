import Foundation

/// Autocomplétion inline (texte fantôme) : construit une demande courte au modèle
/// et nettoie sa réponse pour n'en garder que la suite de la ligne courante.
public enum InlineCompletion {
    /// Lignes de contexte envoyées avant et après le curseur.
    static let linesBefore = 60
    static let linesAfter = 12
    /// Longueur maximale d'une suggestion (une seule ligne).
    static let maximumLength = 160

    /// Demande au modèle : `before` = texte avant le curseur, `after` = texte après.
    public static func request(before: String, after: String, fileName: String) -> AIRequest {
        let head = before.split(separator: "\n", omittingEmptySubsequences: false)
            .suffix(linesBefore).joined(separator: "\n")
        let tail = after.split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(linesAfter).joined(separator: "\n")
        let currentLine = head.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let instructions = """
        You are a code completion engine inside a code editor. \
        Predict the text that comes right after the cursor, on the same line only. \
        Answer with that text alone: no explanation, no markdown, no code fences, \
        and do not repeat the code that is already before the cursor.
        """
        let prompt = """
        File: \(fileName)
        Code before the cursor:
        \(head)<CURSOR>
        Code after the cursor:
        \(tail)
        The current line so far is: \(currentLine)
        Write only the end of this line.
        """
        return AIRequest(instructions: instructions, prompt: prompt, temperature: 0, maximumResponseTokens: 48)
    }

    /// Garde la suite de la ligne courante proposée par le modèle (nil si rien d'utile).
    public static func clean(_ response: String, before: String, after: String = "") -> String? {
        let currentLine = before.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let trimmedLine = currentLine.trimmingCharacters(in: .whitespaces)

        // Lignes utiles : sans les clôtures ``` ni les lignes vides du début.
        var lines = response.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        guard var text = lines.first?.replacingOccurrences(of: "<CURSOR>", with: "") else { return nil }
        text = String(text.reversed().drop(while: { $0.isWhitespace }).reversed())

        // Le modèle répète souvent la ligne déjà écrite : on la retire.
        if !trimmedLine.isEmpty {
            let lead = text.drop(while: { $0 == " " || $0 == "\t" })
            if lead.hasPrefix(trimmedLine) {
                text = String(lead.dropFirst(trimmedLine.count))
            } else if let overlap = longestOverlap(ending: currentLine, starting: String(lead)), overlap >= 3 {
                text = String(lead.dropFirst(overlap))
            }
        }
        // Pas de double espace entre la ligne et la suggestion.
        if currentLine.last?.isWhitespace == true {
            text = String(text.drop(while: { $0 == " " || $0 == "\t" }))
        }
        if text.count > maximumLength { text = String(text.prefix(maximumLength)) }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        // Rien de neuf si la suggestion est déjà écrite juste après le curseur.
        let nextLine = after.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if !nextLine.trimmingCharacters(in: .whitespaces).isEmpty,
           nextLine.trimmingCharacters(in: .whitespaces).hasPrefix(text.trimmingCharacters(in: .whitespaces)) {
            return nil
        }
        return text
    }

    /// Plus long texte qui termine `ending` et commence `starting`.
    static func longestOverlap(ending: String, starting: String) -> Int? {
        let maximum = min(ending.count, starting.count)
        guard maximum > 0 else { return nil }
        for length in stride(from: maximum, through: 1, by: -1)
        where ending.hasSuffix(starting.prefix(length)) {
            return length
        }
        return nil
    }
}
