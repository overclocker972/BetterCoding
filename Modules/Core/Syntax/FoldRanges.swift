public import Foundation

/// Zone repliable : une ligne d'en-tête suivie de lignes plus indentées.
/// Les lignes `startLine + 1 … endLine` sont masquées une fois la zone repliée ;
/// l'en-tête reste visible, suivi d'une pastille « ⋯ ».
public struct FoldRegion: Equatable, Sendable {
    /// Ligne d'en-tête (0…).
    public let startLine: Int
    /// Dernière ligne masquée (0…), toujours > startLine.
    public let endLine: Int
    /// Position du début de la ligne d'en-tête.
    public let headerStart: Int
    /// Position du retour à la ligne qui termine l'en-tête.
    public let headerEnd: Int
    /// Fin du contenu de la dernière ligne masquée (avant son retour à la ligne).
    public let bodyEnd: Int

    public init(startLine: Int, endLine: Int, headerStart: Int, headerEnd: Int, bodyEnd: Int) {
        self.startLine = startLine
        self.endLine = endLine
        self.headerStart = headerStart
        self.headerEnd = headerEnd
        self.bodyEnd = bodyEnd
    }

    /// Caractères cachés : le retour à la ligne de l'en-tête et tout le corps,
    /// sauf le dernier retour à la ligne (la ligne suivante garde sa place).
    public var hiddenRange: NSRange { NSRange(location: headerEnd, length: bodyEnd - headerEnd) }
}

/// Repli fondé sur l'indentation (stratégie par défaut de VS Code) : marche pour
/// tous les langages bien indentés, accolades comme Python ou HTML.
public enum FoldRanges {
    /// Zones repliables, triées par ligne d'en-tête. Les lignes vides ne
    /// comptent pas ; une tabulation vaut `tabWidth` colonnes.
    public static func regions(in text: NSString, tabWidth: Int = 4) -> [FoldRegion] {
        let length = text.length
        guard length > 0 else { return [] }
        var buffer = [UInt16](repeating: 0, count: length)
        buffer.withUnsafeMutableBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return }
            text.getCharacters(base, range: NSRange(location: 0, length: length))
        }

        // Pour chaque ligne : début, fin du contenu, indentation (-1 si vide).
        var starts: [Int] = []
        var ends: [Int] = []
        var indents: [Int] = []
        var index = 0
        while index <= length {
            let start = index
            var column = 0
            var blank = true
            var counting = true
            while index < length, buffer[index] != 10 {
                let character = buffer[index]
                if counting {
                    if character == 32 { column += 1 } else if character == 9 { column += tabWidth - column % tabWidth } else if character == 13 {
                        // Fin de ligne Windows : ignorée.
                    } else {
                        counting = false
                        blank = false
                    }
                }
                index += 1
            }
            var end = index
            if end > start, buffer[end - 1] == 13 { end -= 1 }
            starts.append(start)
            ends.append(end)
            indents.append(blank ? -1 : column)
            index += 1  // saute le retour à la ligne (ou dépasse la fin)
        }

        var result: [FoldRegion] = []
        var stack: [(line: Int, indent: Int)] = []
        var lastNonBlank = -1

        func close(while condition: (Int) -> Bool) {
            while let top = stack.last, condition(top.indent) {
                stack.removeLast()
                if lastNonBlank > top.line {
                    result.append(FoldRegion(
                        startLine: top.line,
                        endLine: lastNonBlank,
                        headerStart: starts[top.line],
                        headerEnd: ends[top.line],
                        bodyEnd: ends[lastNonBlank]
                    ))
                }
            }
        }

        for line in indents.indices {
            let indent = indents[line]
            guard indent >= 0 else { continue }
            close { $0 >= indent }
            stack.append((line, indent))
            lastNonBlank = line
        }
        close { _ in true }
        return result.sorted { $0.startLine < $1.startLine }
    }
}
