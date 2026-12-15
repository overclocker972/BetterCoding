public import Foundation

/// Une parenthèse, un crochet ou une accolade du code.
public struct Bracket: Equatable, Sendable {
    /// Position (UTF-16) du caractère.
    public var location: Int
    /// Vrai pour `(`, `[`, `{`.
    public var isOpening: Bool
    /// Niveau d'imbrication (0 = extérieur). -1 : accolade sans partenaire (affichée en rouge).
    public var depth: Int
    /// Position du partenaire, nil si l'accolade n'est pas fermée / ouverte.
    public var partner: Int?

    public init(location: Int, isOpening: Bool, depth: Int, partner: Int?) {
        self.location = location
        self.isOpening = isOpening
        self.depth = depth
        self.partner = partner
    }
}

/// Paires d'accolades : couleur par niveau et accolade correspondante, comme VS Code.
/// Les accolades dans les chaînes et les commentaires (plages « inertes ») sont ignorées.
public enum BracketPairs {
    /// Au-delà, le texte est trop gros : pas de coloration (l'éditeur reste fluide).
    public static let maxLength = 2_000_000

    /// Toutes les accolades du texte, triées par position.
    /// `inert` : plages à ignorer (chaînes, commentaires), triées et sans chevauchement.
    public static func scan(_ text: NSString, inert: [NSRange] = []) -> [Bracket] {
        let length = text.length
        guard length > 0, length <= maxLength else { return [] }
        var buffer = [UInt16](repeating: 0, count: length)
        buffer.withUnsafeMutableBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return }
            text.getCharacters(base, range: NSRange(location: 0, length: length))
        }

        var result: [Bracket] = []
        // Pile : (caractère fermant attendu, index dans `result`).
        var stack: [(close: UInt16, index: Int)] = []
        var inertIndex = 0
        var index = 0
        while index < length {
            // Saute les plages inertes.
            while inertIndex < inert.count, NSMaxRange(inert[inertIndex]) <= index { inertIndex += 1 }
            if inertIndex < inert.count, inert[inertIndex].location <= index {
                index = NSMaxRange(inert[inertIndex])
                continue
            }
            let character = buffer[index]
            switch character {
            case 40, 91, 123:  // ( [ {
                let close: UInt16 = character == 40 ? 41 : character + 2
                stack.append((close, result.count))
                result.append(Bracket(location: index, isOpening: true, depth: stack.count - 1, partner: nil))
            case 41, 93, 125:  // ) ] }
                if let top = stack.last, top.close == character {
                    stack.removeLast()
                    result[top.index].partner = index
                    let opening = result[top.index]
                    result.append(Bracket(location: index, isOpening: false, depth: opening.depth, partner: opening.location))
                } else {
                    result.append(Bracket(location: index, isOpening: false, depth: -1, partner: nil))
                }
            default:
                break
            }
            index += 1
        }
        // Accolades restées ouvertes : sans partenaire.
        for entry in stack { result[entry.index].depth = -1 }
        return result
    }

    /// Paire à surligner pour un curseur posé en `caret` : l'accolade juste après
    /// le curseur, sinon celle juste avant. Nil si aucune, ou si elle n'a pas de partenaire.
    public static func match(at caret: Int, in brackets: [Bracket]) -> (Int, Int)? {
        for location in [caret, caret - 1] where location >= 0 {
            if let found = bracket(at: location, in: brackets) {
                guard let partner = found.partner else { return nil }
                return (min(found.location, partner), max(found.location, partner))
            }
        }
        return nil
    }

    /// Accolade exactement à `location` (recherche dichotomique).
    public static func bracket(at location: Int, in brackets: [Bracket]) -> Bracket? {
        var low = 0
        var high = brackets.count
        while low < high {
            let middle = (low + high) / 2
            if brackets[middle].location < location { low = middle + 1 } else { high = middle }
        }
        guard low < brackets.count, brackets[low].location == location else { return nil }
        return brackets[low]
    }

    /// Index de la première accolade dont la position est ≥ `location`.
    public static func firstIndex(atOrAfter location: Int, in brackets: [Bracket]) -> Int {
        var low = 0
        var high = brackets.count
        while low < high {
            let middle = (low + high) / 2
            if brackets[middle].location < location { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
