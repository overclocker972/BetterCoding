public import Foundation

/// Analyse syntaxique incrémentale : garde l'état du lexer au début de chaque
/// ligne pour ne réanalyser, après une frappe, que les lignes touchées (et les
/// suivantes tant que l'état de fin change, ex. ouverture d'un commentaire).
public final class IncrementalSyntax {
    /// Appelé pour chaque ligne (ré)analysée : début et longueur en UTF-16
    /// (sans le `\n`), jetons relatifs au début de ligne.
    public typealias Emit = (_ lineStart: Int, _ lineLength: Int, _ tokens: [SyntaxToken]) -> Void

    public private(set) var tokenizer: SyntaxTokenizer
    /// Début (UTF-16) de chaque ligne.
    public private(set) var lineStarts: [Int] = [0]
    /// État du lexer au début de chaque ligne, plus l'état final en dernier.
    public private(set) var lineStates: [LexState]

    public init(language: SyntaxLanguage) {
        tokenizer = SyntaxTokenizer(language: language)
        lineStates = [tokenizer.initialState, tokenizer.initialState]
    }

    public var language: SyntaxLanguage { tokenizer.language }
    public var lineCount: Int { lineStarts.count }

    /// Réanalyse tout le texte.
    public func reset(text: NSString, language: SyntaxLanguage? = nil, emit: Emit) {
        if let language, language != tokenizer.language {
            tokenizer = SyntaxTokenizer(language: language)
        }
        lineStarts = [0] + Self.newlines(in: text, from: 0, to: text.length)
        lineStates = Array(repeating: tokenizer.initialState, count: lineStarts.count + 1)
        var state = tokenizer.initialState
        for line in 0..<lineStarts.count {
            lineStates[line] = state
            state = scan(line: line, text: text, state: state, emit: emit)
        }
        lineStates[lineStarts.count] = state
    }

    /// Met à jour après une modification. `editedRange` est la plage dans le
    /// nouveau texte, `delta` la variation de longueur (comme NSTextStorage).
    public func edit(text: NSString, editedRange: NSRange, delta: Int, emit: Emit) {
        let location = max(0, min(editedRange.location, text.length))
        let newEnd = min(NSMaxRange(editedRange), text.length)
        let oldEnd = newEnd - delta

        let first = lineIndex(containing: location)
        var hi = first + 1
        while hi < lineStarts.count, lineStarts[hi] <= oldEnd { hi += 1 }

        let inserted = Self.newlines(in: text, from: location, to: newEnd)
        for i in hi..<lineStarts.count { lineStarts[i] += delta }
        lineStarts.replaceSubrange((first + 1)..<hi, with: inserted)
        lineStates.replaceSubrange(
            (first + 1)..<hi,
            with: Array(repeating: tokenizer.initialState, count: inserted.count)
        )

        let lastTouched = first + inserted.count
        var line = first
        var state = lineStates[first]
        while line < lineStarts.count {
            let end = scan(line: line, text: text, state: state, emit: emit)
            if line >= lastTouched, lineStates[line + 1] == end { return }
            lineStates[line + 1] = end
            state = end
            line += 1
        }
    }

    // MARK: - Interne

    private func lineIndex(containing location: Int) -> Int {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= location { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    private func lineEnd(_ line: Int, length: Int) -> Int {
        line + 1 < lineStarts.count ? lineStarts[line + 1] - 1 : length
    }

    private func scan(line: Int, text: NSString, state: LexState, emit: Emit) -> LexState {
        let start = lineStarts[line]
        let length = max(0, lineEnd(line, length: text.length) - start)
        var chars = [UInt16](repeating: 0, count: length)
        if length > 0 {
            chars.withUnsafeMutableBufferPointer { buffer in
                text.getCharacters(buffer.baseAddress!, range: NSRange(location: start, length: length))
            }
        }
        let result = tokenizer.tokenize(line: chars, state: state)
        emit(start, length, result.tokens)
        return result.end
    }

    private static func newlines(in text: NSString, from: Int, to: Int) -> [Int] {
        guard to > from else { return [] }
        var chars = [UInt16](repeating: 0, count: to - from)
        chars.withUnsafeMutableBufferPointer { buffer in
            text.getCharacters(buffer.baseAddress!, range: NSRange(location: from, length: to - from))
        }
        var result: [Int] = []
        for (i, c) in chars.enumerated() where c == 10 { result.append(from + i + 1) }
        return result
    }
}
