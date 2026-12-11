import Foundation

/// Un bloc de code ``` trouvé dans une réponse de l'IA.
public struct CodeBlock: Equatable, Sendable {
    /// Langage annoncé après les ``` (peut être vide).
    public var language: String
    public var code: String

    public init(language: String, code: String) {
        self.language = language
        self.code = code
    }

    /// Tous les blocs ``` d'un texte. Un bloc non fermé (réponse en cours) est inclus.
    public static func extract(from text: String) -> [CodeBlock] {
        var blocks: [CodeBlock] = []
        var current: (language: String, lines: [Substring])?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let open = current {
                    blocks.append(CodeBlock(language: open.language, code: open.lines.joined(separator: "\n")))
                    current = nil
                } else {
                    let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    current = (language, [])
                }
            } else if current != nil {
                current?.lines.append(line)
            }
        }
        if let open = current {
            blocks.append(CodeBlock(language: open.language, code: open.lines.joined(separator: "\n")))
        }
        return blocks
    }

    /// Le texte découpé dans l'ordre : explications et blocs de code alternés.
    /// Un bloc non fermé (réponse en cours) est inclus ; les morceaux de texte vides sont omis.
    public static func segments(in text: String) -> [ReplySegment] {
        var segments: [ReplySegment] = []
        var prose: [Substring] = []
        var current: (language: String, lines: [Substring])?

        func flushProse() {
            let joined = prose.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { segments.append(.prose(joined)) }
            prose.removeAll()
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let open = current {
                    segments.append(.code(CodeBlock(language: open.language, code: open.lines.joined(separator: "\n"))))
                    current = nil
                } else {
                    flushProse()
                    current = (trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces), [])
                }
            } else if current != nil {
                current?.lines.append(line)
            } else {
                prose.append(line)
            }
        }
        if let open = current {
            segments.append(.code(CodeBlock(language: open.language, code: open.lines.joined(separator: "\n"))))
        } else {
            flushProse()
        }
        return segments
    }

    /// Le texte hors des blocs de code (explications de l'IA).
    public static func prose(in text: String) -> String {
        var inside = false
        var kept: [Substring] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inside.toggle()
            } else if !inside {
                kept.append(line)
            }
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Morceau d'une réponse : du texte, ou un bloc de code.
public enum ReplySegment: Equatable, Sendable {
    case prose(String)
    case code(CodeBlock)
}

/// Différence ligne à ligne entre deux textes.
public struct LineDiff: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case same, added, removed }

    public struct Line: Equatable, Sendable {
        public var kind: Kind
        public var text: String
        /// Numéro (à partir de 1) dans l'ancien texte, pour `same` et `removed`.
        public var oldNumber: Int?
        /// Numéro (à partir de 1) dans le nouveau texte, pour `same` et `added`.
        public var newNumber: Int?
    }

    public var lines: [Line]

    public var addedCount: Int { lines.count { $0.kind == .added } }
    public var removedCount: Int { lines.count { $0.kind == .removed } }
    public var hasChanges: Bool { lines.contains { $0.kind != .same } }

    /// Au-delà de ce nombre de lignes différentes, on ne cherche plus le meilleur
    /// alignement (trop coûteux) : tout est marqué supprimé puis ajouté.
    public static let maxAlignedLines = 1500

    public init(old: String, new: String) {
        self.init(oldLines: Self.split(old), newLines: Self.split(new))
    }

    public init(oldLines a: [String], newLines b: [String]) {
        // Début et fin communs : rapides et fréquents (l'IA modifie souvent peu de lignes).
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }

        var result: [Line] = []
        for i in 0..<prefix {
            result.append(Line(kind: .same, text: a[i], oldNumber: i + 1, newNumber: i + 1))
        }

        let midA = Array(a[prefix..<(a.count - suffix)])
        let midB = Array(b[prefix..<(b.count - suffix)])
        result += Self.align(midA, midB, oldStart: prefix + 1, newStart: prefix + 1)

        for k in 0..<suffix {
            let i = a.count - suffix + k
            let j = b.count - suffix + k
            result.append(Line(kind: .same, text: a[i], oldNumber: i + 1, newNumber: j + 1))
        }
        lines = result
    }

    static func split(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var parts = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if parts.last == "" { parts.removeLast() }
        return parts
    }

    /// Plus longue sous-suite commune (LCS) sur la partie qui diffère.
    private static func align(_ a: [String], _ b: [String], oldStart: Int, newStart: Int) -> [Line] {
        let n = a.count, m = b.count
        if n == 0 && m == 0 { return [] }
        if n == 0 || m == 0 || n > maxAlignedLines || m > maxAlignedLines {
            return a.enumerated().map { Line(kind: .removed, text: $1, oldNumber: oldStart + $0, newNumber: nil) }
                + b.enumerated().map { Line(kind: .added, text: $1, oldNumber: nil, newNumber: newStart + $0) }
        }
        // table[i][j] = LCS de a[i...] et b[j...], en une seule rangée plate.
        var table = [Int](repeating: 0, count: (n + 1) * (m + 1))
        let width = m + 1
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i * width + j] = a[i] == b[j]
                    ? table[(i + 1) * width + j + 1] + 1
                    : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var lines: [Line] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                lines.append(Line(kind: .same, text: a[i], oldNumber: oldStart + i, newNumber: newStart + j))
                i += 1; j += 1
            } else if j < m, i == n || table[i * width + j + 1] >= table[(i + 1) * width + j] {
                lines.append(Line(kind: .added, text: b[j], oldNumber: nil, newNumber: newStart + j))
                j += 1
            } else {
                lines.append(Line(kind: .removed, text: a[i], oldNumber: oldStart + i, newNumber: nil))
                i += 1
            }
        }
        // Afficher les suppressions avant les ajouts dans chaque bloc modifié.
        return reorderHunks(lines)
    }

    private static func reorderHunks(_ lines: [Line]) -> [Line] {
        var output: [Line] = []
        var removed: [Line] = []
        var added: [Line] = []
        func flush() {
            output += removed + added
            removed.removeAll(); added.removeAll()
        }
        for line in lines {
            switch line.kind {
            case .same: flush(); output.append(line)
            case .removed: removed.append(line)
            case .added: added.append(line)
            }
        }
        flush()
        return output
    }
}

/// Application d'une proposition de l'IA au texte de l'éditeur.
public enum CodePatch {
    /// Remplace les lignes `lines` (numérotées à partir de 1) de `text` par `replacement`.
    /// Sans plage, `replacement` remplace tout le texte. Le saut de ligne final est conservé.
    public static func apply(replacement: String, to text: String, lines: ClosedRange<Int>? = nil) -> String {
        let endsWithNewline = text.hasSuffix("\n")
        var cleaned = replacement
        while cleaned.hasSuffix("\n") { cleaned.removeLast() }
        guard let lines else {
            return endsWithNewline || text.isEmpty ? cleaned + "\n" : cleaned
        }
        var all = LineDiff.split(text)
        let lower = max(1, min(lines.lowerBound, all.count + 1)) - 1
        let upper = max(lower, min(lines.upperBound, all.count))
        all.replaceSubrange(lower..<upper, with: LineDiff.split(cleaned))
        let joined = all.joined(separator: "\n")
        return endsWithNewline ? joined + "\n" : joined
    }

    /// Texte que l'éditeur aurait après application, sur la seule plage concernée,
    /// pour afficher le diff de la proposition.
    public static func original(of text: String, lines: ClosedRange<Int>?) -> String {
        guard let lines else { return text }
        let all = LineDiff.split(text)
        let lower = max(1, min(lines.lowerBound, all.count + 1)) - 1
        let upper = max(lower, min(lines.upperBound, all.count))
        return all[lower..<upper].joined(separator: "\n")
    }
}
