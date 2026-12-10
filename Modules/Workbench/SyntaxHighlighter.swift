import AppKit

/// Coloration syntaxique légère (expressions régulières), en attendant tree-sitter.
///
/// Seuls les paragraphes modifiés sont recolorés à chaque frappe, ce qui reste
/// fluide sur de gros fichiers. Limite connue : une chaîne sur plusieurs lignes
/// (triple guillemets) n'est colorée que ligne par ligne.
@MainActor
final class SyntaxHighlighter: NSObject, @MainActor NSTextStorageDelegate {
    var language: DocumentLanguage = .other {
        didSet { rules = Self.rules(for: language) }
    }
    var font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    private var rules: [Rule] = []

    struct Rule {
        let regex: NSRegularExpression
        let color: NSColor
        let group: Int
    }

    func highlightAll(_ storage: NSTextStorage?) {
        guard let storage else { return }
        highlight(storage, in: NSRange(location: 0, length: storage.length))
    }

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        let paragraph = (textStorage.string as NSString).paragraphRange(for: editedRange)
        highlight(textStorage, in: paragraph)
    }

    private func highlight(_ storage: NSTextStorage, in range: NSRange) {
        guard range.length > 0 else { return }
        storage.beginEditing()
        storage.addAttributes([.foregroundColor: NSColor.textColor, .font: font], range: range)
        let text = storage.string
        for rule in rules {
            rule.regex.enumerateMatches(in: text, range: range) { match, _, _ in
                guard let match else { return }
                let target = match.range(at: rule.group)
                if target.location != NSNotFound { storage.addAttribute(.foregroundColor, value: rule.color, range: target) }
            }
        }
        storage.endEditing()
    }

    // MARK: Règles

    private static func color(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    private static let keyword = color(light: 0xAD3DA4, dark: 0xFF7AB2)
    private static let string = color(light: 0xC41A16, dark: 0xFC6A5D)
    private static let comment = color(light: 0x707F8C, dark: 0x7F8C98)
    private static let number = color(light: 0x1C00CF, dark: 0xD9C97C)
    private static let function = color(light: 0x326D74, dark: 0x67B7A4)
    private static let builtin = color(light: 0x3900A0, dark: 0xA167E6)
    private static let tag = color(light: 0x0F68A0, dark: 0x5DD8FF)
    private static let attribute = color(light: 0x986801, dark: 0xD0A8FF)

    private static func rule(_ pattern: String, _ color: NSColor, group: Int = 0, options: NSRegularExpression.Options = []) -> Rule {
        // Les motifs sont constants : une erreur ici est un bug de programmation.
        Rule(regex: try! NSRegularExpression(pattern: pattern, options: options), color: color, group: group)
    }

    private static func rules(for language: DocumentLanguage) -> [Rule] {
        switch language {
        case .python:
            let keywords = "False|None|True|and|as|assert|async|await|break|class|continue|def|del|elif|else|except|finally|for|from|global|if|import|in|is|lambda|match|case|nonlocal|not|or|pass|raise|return|try|while|with|yield"
            let builtins = "print|len|range|int|float|str|list|dict|set|tuple|bool|sum|min|max|abs|enumerate|zip|map|filter|sorted|reversed|open|input|type|isinstance|round|any|all|super|self"
            return [
                rule(#"\b(\d+(\.\d+)?|0x[0-9a-fA-F]+)\b"#, number),
                rule("\\b(\(builtins))\\b", builtin),
                rule(#"\b(?:def|class)\s+([A-Za-z_]\w*)"#, function, group: 1),
                rule(#"@[A-Za-z_][\w.]*"#, attribute),
                rule("\\b(\(keywords))\\b", keyword),
                rule(#"[rbfu]{0,2}("([^"\\\n]|\\.)*"|'([^'\\\n]|\\.)*')"#, string, options: .caseInsensitive),
                rule(#"#.*$"#, comment, options: .anchorsMatchLines),
            ]
        case .html:
            return [
                rule(#"</?([A-Za-z][\w-]*)"#, tag, group: 1),
                rule(#"\s([A-Za-z_:][\w:.-]*)(?==)"#, attribute, group: 1),
                rule(#""[^"\n]*"|'[^'\n]*'"#, string),
                rule(#"<!--[\s\S]*?-->"#, comment),
            ]
        case .other:
            return []
        }
    }
}
