/// Découpe une ligne de texte en jetons colorés, en partant de l'état laissé par la ligne
/// précédente. Analyseur maison, sans dépendance : il couvre les cas courants de chaque
/// langage sans chercher à comprendre toute la grammaire.
public struct SyntaxTokenizer: Sendable {
    public let language: SyntaxLanguage
    private let grammar: CodeGrammar?

    public init(language: SyntaxLanguage) {
        self.language = language
        self.grammar = CodeGrammar.grammar(for: language)
    }

    /// État au début du fichier.
    public var initialState: LexState {
        language == .css ? .css(depth: 0, inComment: false) : .normal
    }

    /// Jetons de `line` (sans le retour à la ligne) et état à la fin de la ligne.
    public func tokenize(line: [UInt16], state: LexState) -> (tokens: [SyntaxToken], end: LexState) {
        var tokens: [SyntaxToken] = []
        let end: LexState
        switch language {
        case .plain:
            end = .normal
        case .css:
            end = Lexer.css(line, 0, line.count, state, &tokens)
        case .html:
            end = Lexer.html(line, 0, line.count, state, &tokens)
        case .markdown:
            end = Lexer.markdown(line, state, &tokens)
        default:
            if let grammar {
                end = Lexer.code(grammar, line, 0, line.count, state, &tokens)
            } else {
                end = .normal
            }
        }
        return (tokens, end)
    }
}

// MARK: - Caractères utiles

enum Ch {
    static let bang: UInt16 = 33
    static let quote: UInt16 = 34
    static let hash: UInt16 = 35
    static let dollar: UInt16 = 36
    static let percent: UInt16 = 37
    static let amp: UInt16 = 38
    static let apos: UInt16 = 39
    static let lparen: UInt16 = 40
    static let rparen: UInt16 = 41
    static let star: UInt16 = 42
    static let plus: UInt16 = 43
    static let minus: UInt16 = 45
    static let dot: UInt16 = 46
    static let slash: UInt16 = 47
    static let colon: UInt16 = 58
    static let semicolon: UInt16 = 59
    static let lt: UInt16 = 60
    static let eq: UInt16 = 61
    static let gt: UInt16 = 62
    static let question: UInt16 = 63
    static let at: UInt16 = 64
    static let lbracket: UInt16 = 91
    static let backslash: UInt16 = 92
    static let rbracket: UInt16 = 93
    static let underscore: UInt16 = 95
    static let backtick: UInt16 = 96
    static let lbrace: UInt16 = 123
    static let rbrace: UInt16 = 125
    static let tilde: UInt16 = 126
    static let newline: UInt16 = 10
}

// MARK: - Analyseurs

enum Lexer {
    @inline(__always)
    static func add(_ tokens: inout [SyntaxToken], _ start: Int, _ end: Int, _ kind: SyntaxKind) {
        if end > start { tokens.append(SyntaxToken(start: start, length: end - start, kind: kind)) }
    }

    /// `count` fois le caractère `quote` à partir de `index`.
    @inline(__always)
    static func repeated(_ line: [UInt16], _ index: Int, _ end: Int, _ quote: UInt16, _ count: Int) -> Bool {
        guard index + count <= end else { return false }
        for offset in 0..<count where line[index + offset] != quote { return false }
        return true
    }

    static func nextNonSpaceIndex(_ line: [UInt16], _ from: Int, _ end: Int) -> Int? {
        var index = from
        while index < end {
            if !isSpace(line[index]) { return index }
            index += 1
        }
        return nil
    }

    static func nextNonSpace(_ line: [UInt16], _ from: Int, _ end: Int) -> UInt16? {
        nextNonSpaceIndex(line, from, end).map { line[$0] }
    }

    /// Avance dans une chaîne jusqu'au délimiteur de fermeture (les `\` échappent le caractère suivant).
    static func scanString(_ line: [UInt16], _ from: Int, _ end: Int, _ quote: UInt16, _ count: Int) -> (end: Int, closed: Bool) {
        var index = from
        while index < end {
            let c = line[index]
            if c == Ch.backslash {
                index += 2
                continue
            }
            if c == quote, repeated(line, index, end, quote, count) { return (index + count, true) }
            index += 1
        }
        return (end, false)
    }

    // MARK: Code (Python, Swift, JavaScript, C…)

    static func code(
        _ g: CodeGrammar, _ line: [UInt16], _ from: Int, _ to: Int, _ start: LexState, _ tokens: inout [SyntaxToken]
    ) -> LexState {
        var i = from

        // Reprise d'un commentaire ou d'une chaîne ouverts sur une ligne précédente.
        switch start {
        case .blockComment:
            if let close = g.blockComment?.close {
                if let at = find(close, in: line, from: i, end: to) {
                    add(&tokens, i, at + close.count, .comment)
                    i = at + close.count
                } else {
                    add(&tokens, i, to, .comment)
                    return .blockComment
                }
            }
        case let .string(quote, count):
            let (end, closed) = scanString(line, i, to, quote, count)
            add(&tokens, i, end, .string)
            if !closed { return start }
            i = end
        default:
            break
        }

        var pending: SyntaxKind?
        while i < to {
            let c = line[i]
            if isSpace(c) {
                i += 1
                continue
            }
            if g.lineComments.contains(where: { matches(line, i, to, $0) }) {
                add(&tokens, i, to, .comment)
                return .normal
            }
            if let block = g.blockComment, matches(line, i, to, block.open) {
                pending = nil
                if let at = find(block.close, in: line, from: i + block.open.count, end: to) {
                    add(&tokens, i, at + block.close.count, .comment)
                    i = at + block.close.count
                    continue
                }
                add(&tokens, i, to, .comment)
                return .blockComment
            }
            if c == Ch.hash, let next = hash(g, line, from, i, to, &tokens) {
                pending = nil
                i = next
                continue
            }
            if let (next, open) = stringAt(g, line, i, i, to, &tokens) {
                if let open { return open }
                pending = nil
                i = next
                continue
            }
            if let prefix = g.attributePrefix, c == prefix, i + 1 < to, isIdentifierStart(line[i + 1]) {
                var j = i + 2
                while j < to,
                      isIdentifierPart(line[j]) || (line[j] == Ch.dot && j + 1 < to && isIdentifierStart(line[j + 1])) {
                    j += 1
                }
                add(&tokens, i, j, .attribute)
                pending = nil
                i = j
                continue
            }
            if let prefix = g.variablePrefix, c == prefix, i + 1 < to {
                let n = line[i + 1]
                var j = i + 1
                if n == Ch.lbrace {
                    j = find([Ch.rbrace], in: line, from: i + 2, end: to).map { $0 + 1 } ?? to
                } else if isIdentifierStart(n) {
                    j = i + 2
                    while j < to, isIdentifierPart(line[j]) { j += 1 }
                } else if isDigit(n) || [Ch.at, Ch.hash, Ch.question, Ch.star, Ch.bang, Ch.dollar, Ch.minus].contains(n) {
                    j = i + 2
                }
                if j > i + 1 {
                    add(&tokens, i, j, .property)
                    i = j
                    continue
                }
            }
            if isDigit(c)
                || (c == Ch.dot && i + 1 < to && isDigit(line[i + 1]) && (i == from || !isIdentifierPart(line[i - 1]))) {
                var j = i + 1
                while j < to, isIdentifierPart(line[j]) || (line[j] == Ch.dot && j + 1 < to && isDigit(line[j + 1])) {
                    j += 1
                }
                add(&tokens, i, j, .number)
                pending = nil
                i = j
                continue
            }
            if isIdentifierStart(c) || (c != Ch.minus && g.identifierExtras.contains(c)) {
                var j = i + 1
                while j < to, isIdentifierPart(line[j]) || g.identifierExtras.contains(line[j]) { j += 1 }

                // Préfixe de chaîne Python : r"…", f'…', rb"""…""".
                if j < to, j - i <= 2, !g.stringPrefixes.isEmpty,
                   line[i..<j].allSatisfy({ g.stringPrefixes.contains($0) }),
                   let (next, open) = stringAt(g, line, i, j, to, &tokens) {
                    if let open { return open }
                    pending = nil
                    i = next
                    continue
                }

                let word = String(decoding: line[i..<j], as: UTF16.self)
                if g.keywords.contains(word) {
                    add(&tokens, i, j, .keyword)
                    pending = g.declarations[word]
                    i = j
                    continue
                }
                var end = j
                let kind: SyntaxKind?
                if let declared = pending {
                    kind = declared
                } else if g.bangMacros, j < to, line[j] == Ch.bang {
                    kind = .function
                    end = j + 1
                } else if g.builtins.contains(word) {
                    kind = .builtin
                } else if nextNonSpace(line, j, to) == Ch.lparen {
                    kind = .function
                } else if g.capitalizedTypes, isUpper(line[i]), line[i..<j].contains(where: isLower) {
                    kind = .type
                } else {
                    kind = nil
                }
                if let kind { add(&tokens, i, end, kind) }
                pending = nil
                i = end
                continue
            }
            // Ponctuation et opérateurs : pas de couleur.
            pending = nil
            i += 1
        }
        return .normal
    }

    /// Chaîne commençant à `at` (le jeton commence à `tokenStart`, avant un éventuel préfixe).
    /// Renvoie la position suivante et l'état si la chaîne reste ouverte, ou `nil` s'il n'y a pas de chaîne.
    static func stringAt(
        _ g: CodeGrammar, _ line: [UInt16], _ tokenStart: Int, _ at: Int, _ to: Int, _ tokens: inout [SyntaxToken]
    ) -> (next: Int, open: LexState?)? {
        let c = line[at]
        for (quote, count) in g.multiline where c == quote && repeated(line, at, to, quote, count) {
            let (end, closed) = scanString(line, at + count, to, quote, count)
            add(&tokens, tokenStart, end, .string)
            return (end, closed ? nil : .string(quote: quote, count: count))
        }
        guard g.quotes.contains(c) else { return nil }
        let (end, _) = scanString(line, at + 1, to, c, 1)
        var kind = SyntaxKind.string
        if g.stringKeys, nextNonSpace(line, end, to) == Ch.colon { kind = .property }
        add(&tokens, tokenStart, end, kind)
        return (end, nil)
    }

    /// `#` selon le langage : directive, attribut Rust… Renvoie `nil` si `#` n'a pas de sens ici.
    static func hash(
        _ g: CodeGrammar, _ line: [UInt16], _ from: Int, _ i: Int, _ to: Int, _ tokens: inout [SyntaxToken]
    ) -> Int? {
        switch g.hashMode {
        case .none:
            return nil
        case .preprocessor:
            guard line[from..<i].allSatisfy(isSpace) else { return nil }
            var j = i + 1
            while j < to, isSpace(line[j]) { j += 1 }
            let wordStart = j
            while j < to, isIdentifierPart(line[j]) { j += 1 }
            add(&tokens, i, j, .keyword)
            let word = String(decoding: line[wordStart..<j], as: UTF16.self)
            if word == "include" || word == "import",
               let open = nextNonSpaceIndex(line, j, to), line[open] == Ch.lt,
               let close = find([Ch.gt], in: line, from: open, end: to) {
                add(&tokens, open, close + 1, .string)
                return close + 1
            }
            return j
        case .directive:
            guard i + 1 < to, isIdentifierStart(line[i + 1]) else { return nil }
            var j = i + 2
            while j < to, isIdentifierPart(line[j]) { j += 1 }
            add(&tokens, i, j, .keyword)
            return j
        case .rustAttribute:
            var j = i + 1
            if j < to, line[j] == Ch.bang { j += 1 }
            guard j < to, line[j] == Ch.lbracket else { return nil }
            let end = find([Ch.rbracket], in: line, from: j, end: to).map { $0 + 1 } ?? to
            add(&tokens, i, end, .attribute)
            return end
        }
    }

    // MARK: CSS

    /// Fin d'un identifiant CSS (lettres, chiffres, `-`, `_`).
    static func cssIdentEnd(_ line: [UInt16], _ from: Int, _ to: Int) -> Int {
        var j = from
        while j < to, isIdentifierPart(line[j]) || line[j] == Ch.minus { j += 1 }
        return j
    }

    static func isCSSIdentStart(_ line: [UInt16], _ i: Int, _ to: Int) -> Bool {
        let c = line[i]
        if isIdentifierStart(c) { return true }
        return c == Ch.minus && i + 1 < to && (isIdentifierStart(line[i + 1]) || line[i + 1] == Ch.minus)
    }

    static func css(
        _ line: [UInt16], _ from: Int, _ to: Int, _ start: LexState, _ tokens: inout [SyntaxToken]
    ) -> LexState {
        var depth = 0
        var i = from
        let open = utf16("/*"), close = utf16("*/")
        if case let .css(savedDepth, inComment) = start {
            depth = savedDepth
            if inComment {
                guard let at = find(close, in: line, from: i, end: to) else {
                    add(&tokens, i, to, .comment)
                    return .css(depth: depth, inComment: true)
                }
                add(&tokens, i, at + 2, .comment)
                i = at + 2
            }
        }
        var inValue = false
        while i < to {
            let c = line[i]
            if isSpace(c) {
                i += 1
                continue
            }
            if matches(line, i, to, open) {
                guard let at = find(close, in: line, from: i + 2, end: to) else {
                    add(&tokens, i, to, .comment)
                    return .css(depth: depth, inComment: true)
                }
                add(&tokens, i, at + 2, .comment)
                i = at + 2
                continue
            }
            switch c {
            case Ch.lbrace:
                depth += 1
                inValue = false
                i += 1
                continue
            case Ch.rbrace:
                depth = max(0, depth - 1)
                inValue = false
                i += 1
                continue
            case Ch.semicolon:
                inValue = false
                i += 1
                continue
            case Ch.quote, Ch.apos:
                let (end, _) = scanString(line, i + 1, to, c, 1)
                add(&tokens, i, end, .string)
                i = end
                continue
            case Ch.at where i + 1 < to && isIdentifierStart(line[i + 1]):
                let end = cssIdentEnd(line, i + 1, to)
                add(&tokens, i, end, .keyword)
                i = end
                continue
            default:
                break
            }

            if inValue {
                if c == Ch.hash {
                    let end = cssIdentEnd(line, i + 1, to)
                    add(&tokens, i, end, .number)
                    i = max(end, i + 1)
                    continue
                }
                if isDigit(c) || ((c == Ch.dot || c == Ch.minus) && i + 1 < to && isDigit(line[i + 1])) {
                    var j = i + 1
                    while j < to, isIdentifierPart(line[j]) || line[j] == Ch.dot || line[j] == Ch.percent { j += 1 }
                    add(&tokens, i, j, .number)
                    i = j
                    continue
                }
                if c == Ch.bang, i + 1 < to, isIdentifierStart(line[i + 1]) {
                    let end = cssIdentEnd(line, i + 1, to)
                    add(&tokens, i, end, .keyword)
                    i = end
                    continue
                }
                if isCSSIdentStart(line, i, to) {
                    let end = cssIdentEnd(line, i, to)
                    let kind: SyntaxKind
                    if end < to, line[end] == Ch.lparen {
                        kind = .function
                    } else if line[i] == Ch.minus, line[i + 1] == Ch.minus {
                        kind = .property
                    } else {
                        kind = .builtin
                    }
                    add(&tokens, i, end, kind)
                    i = end
                    continue
                }
                i += 1
                continue
            }

            // Dans un bloc : un nom suivi de « : » est une propriété ; sinon, sélecteur imbriqué.
            if depth > 0, isCSSIdentStart(line, i, to) {
                let end = cssIdentEnd(line, i, to)
                if let colon = nextNonSpaceIndex(line, end, to), line[colon] == Ch.colon {
                    add(&tokens, i, end, .property)
                    inValue = true
                    i = colon + 1
                } else {
                    add(&tokens, i, end, .tag)
                    i = end
                }
                continue
            }

            // Sélecteurs.
            switch c {
            case Ch.dot where i + 1 < to && isCSSIdentStart(line, i + 1, to):
                let end = cssIdentEnd(line, i + 1, to)
                add(&tokens, i, end, .type)
                i = end
                continue
            case Ch.hash where i + 1 < to && (isIdentifierPart(line[i + 1]) || line[i + 1] == Ch.minus):
                let end = cssIdentEnd(line, i + 1, to)
                add(&tokens, i, end, .attribute)
                i = end
                continue
            case Ch.colon:
                var j = i + 1
                if j < to, line[j] == Ch.colon { j += 1 }
                if j < to, isCSSIdentStart(line, j, to) {
                    let end = cssIdentEnd(line, j, to)
                    add(&tokens, i, end, .builtin)
                    i = end
                    continue
                }
            case Ch.lbracket:
                let end = find([Ch.rbracket], in: line, from: i, end: to).map { $0 + 1 } ?? to
                add(&tokens, i, end, .attribute)
                i = end
                continue
            default:
                if isIdentifierStart(c) {
                    let end = cssIdentEnd(line, i, to)
                    add(&tokens, i, end, .tag)
                    i = end
                    continue
                }
            }
            i += 1
        }
        return .css(depth: depth, inComment: false)
    }

    // MARK: HTML

    private static let commentOpen = utf16("<!--")
    private static let commentClose = utf16("-->")
    private static let scriptClose = utf16("</script")
    private static let styleClose = utf16("</style")

    static func html(
        _ line: [UInt16], _ from: Int, _ to: Int, _ start: LexState, _ tokens: inout [SyntaxToken]
    ) -> LexState {
        var state = start
        var i = from
        while true {
            switch state {
            case .htmlComment:
                guard let at = find(commentClose, in: line, from: i, end: to) else {
                    add(&tokens, i, to, .comment)
                    return .htmlComment
                }
                add(&tokens, i, at + commentClose.count, .comment)
                i = at + commentClose.count
                state = .normal

            case let .script(inner):
                let close = find(scriptClose, in: line, from: i, end: to, ignoringCase: true)
                let innerEnd = code(.javascript, line, i, close ?? to, inner, &tokens)
                guard let close else { return .script(innerEnd) }
                i = close
                state = .normal

            case let .style(inner):
                let close = find(styleClose, in: line, from: i, end: to, ignoringCase: true)
                let innerEnd = css(line, i, close ?? to, inner, &tokens)
                guard let close else { return .style(innerEnd) }
                i = close
                state = .normal

            case let .htmlTag(quote, opens):
                (i, state) = tagBody(line, i, to, quote, opens, &tokens)
                if case .htmlTag = state { return state }

            default:
                var found = false
                while i < to {
                    let c = line[i]
                    if c == Ch.amp {
                        i = entity(line, i, to, &tokens)
                        continue
                    }
                    if c == Ch.lt, let opened = tagOpen(line, i, to, &tokens) {
                        (i, state) = opened
                        found = true
                        break
                    }
                    i += 1
                }
                if !found { return .normal }
            }
        }
    }

    /// `<…` : commentaire, doctype, balise ouvrante ou fermante. `nil` si ce n'est pas une balise.
    static func tagOpen(_ line: [UInt16], _ i: Int, _ to: Int, _ tokens: inout [SyntaxToken]) -> (Int, LexState)? {
        guard i + 1 < to else { return nil }
        let n = line[i + 1]
        if matches(line, i, to, commentOpen) {
            add(&tokens, i, i + commentOpen.count, .comment)
            return (i + commentOpen.count, .htmlComment)
        }
        if n == Ch.bang || n == Ch.question {
            let end = find([Ch.gt], in: line, from: i, end: to).map { $0 + 1 } ?? to
            add(&tokens, i, end, .keyword)
            return (end, .normal)
        }
        let closing = n == Ch.slash
        let nameStart = closing ? i + 2 : i + 1
        guard nameStart < to, isIdentifierStart(line[nameStart]) else { return nil }
        var j = nameStart + 1
        while j < to, isIdentifierPart(line[j]) || line[j] == Ch.minus || line[j] == Ch.colon || line[j] == Ch.dot {
            j += 1
        }
        add(&tokens, i, j, .tag)
        if closing {
            guard let gt = find([Ch.gt], in: line, from: j, end: to) else { return (j, .htmlTag(quote: 0, opens: 0)) }
            add(&tokens, gt, gt + 1, .tag)
            return (gt + 1, .normal)
        }
        let name = String(decoding: line[nameStart..<j], as: UTF16.self).lowercased()
        let opens: UInt8 = name == "script" ? 1 : name == "style" ? 2 : 0
        return (j, .htmlTag(quote: 0, opens: opens))
    }

    /// Attributs d'une balise, jusqu'au `>`.
    static func tagBody(
        _ line: [UInt16], _ from: Int, _ to: Int, _ quote: UInt16, _ opens: UInt8, _ tokens: inout [SyntaxToken]
    ) -> (Int, LexState) {
        var i = from
        if quote != 0 {
            guard let at = find([quote], in: line, from: i, end: to) else {
                add(&tokens, i, to, .string)
                return (to, .htmlTag(quote: quote, opens: opens))
            }
            add(&tokens, i, at + 1, .string)
            i = at + 1
        }
        var afterEquals = false
        while i < to {
            let c = line[i]
            if isSpace(c) {
                i += 1
                continue
            }
            if c == Ch.gt {
                add(&tokens, i, i + 1, .tag)
                let next: LexState = switch opens {
                case 1: .script(.normal)
                case 2: .style(.css(depth: 0, inComment: false))
                default: .normal
                }
                return (i + 1, next)
            }
            if c == Ch.slash, i + 1 < to, line[i + 1] == Ch.gt {
                add(&tokens, i, i + 2, .tag)
                return (i + 2, .normal)
            }
            if c == Ch.eq {
                afterEquals = true
                i += 1
                continue
            }
            if c == Ch.quote || c == Ch.apos {
                guard let at = find([c], in: line, from: i + 1, end: to) else {
                    add(&tokens, i, to, .string)
                    return (to, .htmlTag(quote: c, opens: opens))
                }
                add(&tokens, i, at + 1, .string)
                afterEquals = false
                i = at + 1
                continue
            }
            var j = i
            while j < to {
                let d = line[j]
                if isSpace(d) || d == Ch.eq || d == Ch.gt || d == Ch.quote || d == Ch.apos { break }
                if d == Ch.slash, j + 1 < to, line[j + 1] == Ch.gt { break }
                j += 1
            }
            if j == i { j = i + 1 }
            add(&tokens, i, j, afterEquals ? .string : .attribute)
            afterEquals = false
            i = j
        }
        return (to, .htmlTag(quote: 0, opens: opens))
    }

    /// Entité `&amp;`, `&#233;`. Renvoie la position suivante.
    static func entity(_ line: [UInt16], _ i: Int, _ to: Int, _ tokens: inout [SyntaxToken]) -> Int {
        var j = i + 1
        if j < to, line[j] == Ch.hash { j += 1 }
        while j < to, j - i <= 10, isIdentifierPart(line[j]) { j += 1 }
        if j < to, line[j] == Ch.semicolon, j > i + 1 {
            add(&tokens, i, j + 1, .builtin)
            return j + 1
        }
        return i + 1
    }

    // MARK: Markdown

    static func markdown(_ line: [UInt16], _ start: LexState, _ tokens: inout [SyntaxToken]) -> LexState {
        let to = line.count
        var s = 0
        while s < to, isSpace(line[s]) { s += 1 }
        let fence = repeated(line, s, to, Ch.backtick, 3) || repeated(line, s, to, Ch.tilde, 3)
        if start == .fencedCode {
            if fence {
                add(&tokens, s, to, .keyword)
                return .normal
            }
            add(&tokens, 0, to, .string)
            return .fencedCode
        }
        if fence {
            add(&tokens, s, to, .keyword)
            return .fencedCode
        }
        guard s < to else { return .normal }
        let c = line[s]
        if c == Ch.hash {
            var k = s
            while k < to, line[k] == Ch.hash { k += 1 }
            if k - s <= 6, k == to || isSpace(line[k]) {
                add(&tokens, s, to, .heading)
                return .normal
            }
        }
        if c == Ch.gt {
            add(&tokens, s, to, .comment)
            return .normal
        }
        let rest = line[s..<to]
        if c == Ch.minus || c == Ch.star || c == Ch.underscore,
           rest.allSatisfy({ $0 == c || isSpace($0) }), rest.count(where: { $0 == c }) >= 3 {
            add(&tokens, s, to, .keyword)
            return .normal
        }
        var i = s
        if c == Ch.minus || c == Ch.star || c == Ch.plus, s + 1 < to, isSpace(line[s + 1]) {
            add(&tokens, s, s + 1, .keyword)
            i = s + 1
        } else if isDigit(c) {
            var k = s
            while k < to, isDigit(line[k]) { k += 1 }
            if k < to, line[k] == Ch.dot || line[k] == Ch.rparen, k + 1 == to || isSpace(line[k + 1]) {
                add(&tokens, s, k + 1, .keyword)
                i = k + 1
            }
        }
        markdownInline(line, i, to, &tokens)
        return .normal
    }

    static func markdownInline(_ line: [UInt16], _ from: Int, _ to: Int, _ tokens: inout [SyntaxToken]) {
        var i = from
        while i < to {
            let c = line[i]
            if c == Ch.backslash {
                i += 2
                continue
            }
            if c == Ch.backtick, let at = find([Ch.backtick], in: line, from: i + 1, end: to) {
                add(&tokens, i, at + 1, .string)
                i = at + 1
                continue
            }
            if c == Ch.star || c == Ch.underscore {
                let marker: [UInt16] = i + 1 < to && line[i + 1] == c ? [c, c] : [c]
                let inner = i + marker.count
                let insideWord = c == Ch.underscore && i > 0 && isIdentifierPart(line[i - 1])
                if !insideWord, inner < to, !isSpace(line[inner]),
                   let at = find(marker, in: line, from: inner + 1, end: to) {
                    add(&tokens, i, at + marker.count, .emphasis)
                    i = at + marker.count
                    continue
                }
                i += marker.count
                continue
            }
            if c == Ch.lbracket || (c == Ch.bang && i + 1 < to && line[i + 1] == Ch.lbracket) {
                let open = c == Ch.bang ? i + 1 : i
                if let close = find([Ch.rbracket], in: line, from: open + 1, end: to),
                   close + 1 < to, line[close + 1] == Ch.lparen,
                   let paren = find([Ch.rparen], in: line, from: close + 1, end: to) {
                    add(&tokens, i, paren + 1, .link)
                    i = paren + 1
                    continue
                }
            }
            if c == Ch.lt, matches(line, i + 1, to, utf16("http")),
               let close = find([Ch.gt], in: line, from: i, end: to) {
                add(&tokens, i, close + 1, .link)
                i = close + 1
                continue
            }
            i += 1
        }
    }
}
