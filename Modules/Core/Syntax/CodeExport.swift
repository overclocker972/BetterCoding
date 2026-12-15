import Foundation

/// Thème de couleurs pour exporter du code (HTML, PDF, capture stylée).
/// Les couleurs sont en hexadécimal `0xRRGGBB`.
public struct CodeTheme: Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var isDark: Bool
    public var background: UInt32
    public var foreground: UInt32
    public var lineNumber: UInt32
    public var colors: [SyntaxKind: UInt32]

    public init(id: String, isDark: Bool, background: UInt32, foreground: UInt32, lineNumber: UInt32,
                colors: [SyntaxKind: UInt32]) {
        self.id = id
        self.isDark = isDark
        self.background = background
        self.foreground = foreground
        self.lineNumber = lineNumber
        self.colors = colors
    }

    public func color(for kind: SyntaxKind?) -> UInt32 {
        kind.flatMap { colors[$0] } ?? foreground
    }

    /// Couleurs de l'éditeur en mode clair.
    public static let light = CodeTheme(
        id: "light", isDark: false, background: 0xFFFFFF, foreground: 0x1F1F24, lineNumber: 0xA0A4AA,
        colors: [
            .keyword: 0xAD3DA4, .string: 0xC41A16, .comment: 0x707F8C, .number: 0x1C00CF,
            .function: 0x326D74, .type: 0x0B4F79, .builtin: 0x3900A0, .attribute: 0x986801,
            .tag: 0x0F68A0, .property: 0x2D7F5E, .heading: 0x0F68A0, .emphasis: 0x986801, .link: 0x0E0EFF,
        ]
    )

    /// Couleurs de l'éditeur en mode sombre.
    public static let dark = CodeTheme(
        id: "dark", isDark: true, background: 0x1F1F24, foreground: 0xE6E6E6, lineNumber: 0x6C7079,
        colors: [
            .keyword: 0xFF7AB2, .string: 0xFC6A5D, .comment: 0x7F8C98, .number: 0xD9C97C,
            .function: 0x67B7A4, .type: 0x9EF1DD, .builtin: 0xA167E6, .attribute: 0xD0A8FF,
            .tag: 0x5DD8FF, .property: 0x8FD9A8, .heading: 0x5DD8FF, .emphasis: 0xE5C07B, .link: 0x6699FF,
        ]
    )

    /// Bleu nuit, pour les captures.
    public static let midnight = CodeTheme(
        id: "midnight", isDark: true, background: 0x0F1629, foreground: 0xD6DEEB, lineNumber: 0x4B5675,
        colors: [
            .keyword: 0xC792EA, .string: 0xECC48D, .comment: 0x637777, .number: 0xF78C6C,
            .function: 0x82AAFF, .type: 0xFFCB8B, .builtin: 0x7FDBCA, .attribute: 0xADDB67,
            .tag: 0x7FDBCA, .property: 0xADDB67, .heading: 0x82AAFF, .emphasis: 0xFFCB8B, .link: 0x82AAFF,
        ]
    )

    /// Papier crème, doux pour les yeux.
    public static let paper = CodeTheme(
        id: "paper", isDark: false, background: 0xFBF7EE, foreground: 0x3B3A36, lineNumber: 0xB5AE9E,
        colors: [
            .keyword: 0x8B3D9E, .string: 0x3F7F3A, .comment: 0x9A9384, .number: 0xB0561C,
            .function: 0x2D5FA0, .type: 0x8A6A00, .builtin: 0x6A4FB0, .attribute: 0xA0522D,
            .tag: 0x2D5FA0, .property: 0x2F7F75, .heading: 0x2D5FA0, .emphasis: 0xA0522D, .link: 0x2D5FA0,
        ]
    )

    public static let all: [CodeTheme] = [.dark, .light, .midnight, .paper]

    public static func named(_ id: String) -> CodeTheme {
        all.first { $0.id == id } ?? .dark
    }
}

/// Découpe et conversion du code pour l'export : morceaux colorés, HTML autonome.
public enum CodeExport {
    /// Un morceau de ligne et sa sorte de jeton (`nil` = texte normal).
    public struct Segment: Equatable, Sendable {
        public var text: String
        public var kind: SyntaxKind?

        public init(_ text: String, _ kind: SyntaxKind? = nil) {
            self.text = text
            self.kind = kind
        }
    }

    /// Lignes du texte (sans les retours à la ligne), chacune découpée en morceaux colorés.
    /// Les morceaux voisins de même sorte sont fusionnés.
    public static func lines(of text: String, language: SyntaxLanguage) -> [[Segment]] {
        let tokenizer = SyntaxTokenizer(language: language)
        var state = tokenizer.initialState
        var result: [[Segment]] = []
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            var line = String(rawLine)
            if line.hasSuffix("\r") { line.removeLast() }
            let units = Array(line.utf16)
            let (tokens, end) = tokenizer.tokenize(line: units, state: state)
            state = end
            result.append(segments(of: line as NSString, tokens: tokens))
        }
        return result
    }

    private static func segments(of line: NSString, tokens: [SyntaxToken]) -> [Segment] {
        var segments: [Segment] = []
        func append(_ range: NSRange, _ kind: SyntaxKind?) {
            guard range.length > 0 else { return }
            let piece = line.substring(with: range)
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1].text += piece
            } else {
                segments.append(Segment(piece, kind))
            }
        }
        var position = 0
        for token in tokens.sorted(by: { $0.start < $1.start }) where token.length > 0 {
            let start = max(token.start, position)
            let end = min(token.start + token.length, line.length)
            guard start < end else { continue }
            append(NSRange(location: position, length: start - position), nil)
            append(NSRange(location: start, length: end - start), token.kind)
            position = end
        }
        append(NSRange(location: position, length: line.length - position), nil)
        return segments
    }

    /// Échappe `&`, `<`, `>` et `"` pour le HTML.
    public static func escapeHTML(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(character)
            }
        }
        return out
    }

    public static func hex(_ color: UInt32) -> String {
        String(format: "#%06X", color & 0xFFFFFF)
    }

    /// Bloc `<pre>` coloré, avec les couleurs écrites en ligne (fonctionne aussi collé
    /// dans un mail ou importé par AppKit pour le PDF).
    public static func htmlBlock(_ text: String, language: SyntaxLanguage, theme: CodeTheme, lineNumbers: Bool) -> String {
        let lines = lines(of: text, language: language)
        let width = String(lines.count).count
        var html = "<pre class=\"code\" style=\"background:\(hex(theme.background));color:\(hex(theme.foreground));"
        html += "font-family:Menlo,'SF Mono',monospace;font-size:12px;line-height:1.45;padding:14px 16px;"
        html += "border-radius:10px;overflow-x:auto;tab-size:4;white-space:pre\">"
        for (index, line) in lines.enumerated() {
            if index > 0 { html += "\n" }
            if lineNumbers {
                let number = String(index + 1)
                let padded = String(repeating: " ", count: width - number.count) + number
                html += "<span class=\"ln\" style=\"color:\(hex(theme.lineNumber));user-select:none\">\(padded)  </span>"
            }
            for segment in line {
                let escaped = escapeHTML(segment.text)
                if let kind = segment.kind {
                    var style = "color:\(hex(theme.color(for: kind)))"
                    if kind == .comment { style += ";font-style:italic" }
                    if kind == .keyword || kind == .heading { style += ";font-weight:600" }
                    html += "<span style=\"\(style)\">\(escaped)</span>"
                } else {
                    html += escaped
                }
            }
        }
        html += "</pre>"
        return html
    }

    /// Page HTML autonome (sans ressource externe) contenant le code coloré.
    public static func htmlDocument(title: String, text: String, language: SyntaxLanguage,
                                    theme: CodeTheme, lineNumbers: Bool = true) -> String {
        let page = theme.isDark ? 0x15151A : 0xF4F4F6
        let ink = theme.isDark ? 0xDDDDDD : 0x222222
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(escapeHTML(title))</title>
        <meta name="generator" content="BetterCoding">
        <style>body{margin:24px;background:\(hex(UInt32(page)));color:\(hex(UInt32(ink)));\
        font-family:-apple-system,'Helvetica Neue',sans-serif}h1{font-size:15px;font-weight:600;margin:0 0 12px}</style>
        </head><body>
        <h1>\(escapeHTML(title))</h1>
        \(htmlBlock(text, language: language, theme: theme, lineNumbers: lineNumbers))
        </body></html>
        """
    }
}

extension CodeExport {
    /// Morceau de code pour une capture : les lignes touchées par la sélection
    /// (positions UTF-16), sans l'indentation commune, et le numéro de la première ligne.
    /// Sans sélection : tout le texte. Les lignes vides du début et de la fin sont retirées.
    public static func excerpt(of text: String, selectionLocation: Int, selectionLength: Int,
                               maxLines: Int = 400) -> (text: String, firstLine: Int) {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
            .map(String.init)
        var first = 0
        if selectionLength > 0 {
            let units = Array(text.utf16)
            let start = min(max(0, selectionLocation), units.count)
            var end = min(units.count, start + selectionLength)
            // Une sélection qui finit juste après un retour à la ligne ne prend pas la ligne suivante.
            if end > start, units[end - 1] == 10 { end -= 1 }
            let startLine = units[..<start].reduce(0) { $1 == 10 ? $0 + 1 : $0 }
            let endLine = units[..<end].reduce(0) { $1 == 10 ? $0 + 1 : $0 }
            first = startLine
            lines = Array(lines[startLine...min(endLine, lines.count - 1)])
        }
        while let last = lines.last, last.allSatisfy(\.isWhitespace), lines.count > 1 { lines.removeLast() }
        while let head = lines.first, head.allSatisfy(\.isWhitespace), lines.count > 1 {
            lines.removeFirst()
            first += 1
        }
        if lines.count > maxLines { lines = Array(lines.prefix(maxLines)) }
        let indent = lines.filter { !$0.allSatisfy(\.isWhitespace) }
            .map { $0.prefix { $0 == " " || $0 == "\t" }.count }
            .min() ?? 0
        if indent > 0 {
            lines = lines.map { $0.allSatisfy(\.isWhitespace) ? "" : String($0.dropFirst(indent)) }
        }
        return (lines.joined(separator: "\n"), first + 1)
    }
}
