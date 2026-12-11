import Foundation

/// Langage utilisé pour la coloration syntaxique, déduit de l'extension du fichier.
public enum SyntaxLanguage: String, Sendable, CaseIterable {
    case plain, python, html, css, javascript, typescript, json, swift, c, cpp, java, rust, go, shell, markdown

    public init(fileName: String) {
        let name = (fileName as NSString).lastPathComponent.lowercased()
        switch name {
        case "makefile", "dockerfile", ".zshrc", ".bashrc", ".bash_profile", ".zprofile", ".profile":
            self = .shell
            return
        default: break
        }
        switch (name as NSString).pathExtension {
        case "py", "pyw", "pyi": self = .python
        case "html", "htm", "xhtml", "svg", "xml", "plist": self = .html
        case "css": self = .css
        case "js", "mjs", "cjs", "jsx": self = .javascript
        case "ts", "tsx", "mts", "cts": self = .typescript
        case "json", "jsonc", "webmanifest": self = .json
        case "swift": self = .swift
        case "c", "h", "m": self = .c
        case "cpp", "cc", "cxx", "hpp", "hh", "hxx", "mm": self = .cpp
        case "java", "kt", "kts": self = .java
        case "rs": self = .rust
        case "go": self = .go
        case "sh", "bash", "zsh", "command": self = .shell
        case "md", "markdown": self = .markdown
        default: self = .plain
        }
    }
}

/// Sorte de jeton : chaque sorte reçoit une couleur du thème.
public enum SyntaxKind: UInt8, Sendable, CaseIterable {
    case keyword, string, comment, number, function, type, builtin, attribute, tag, property
    case heading, emphasis, link
}

/// Jeton coloré dans une ligne. Les positions sont en unités UTF-16 depuis le début de la ligne
/// (les mêmes que `NSString` / `NSRange`).
public struct SyntaxToken: Equatable, Sendable {
    public var start: Int
    public var length: Int
    public var kind: SyntaxKind

    public init(start: Int, length: Int, kind: SyntaxKind) {
        self.start = start
        self.length = length
        self.kind = kind
    }
}

/// État de l'analyseur au début d'une ligne : ce qui reste « ouvert » à la fin de la
/// ligne précédente (commentaire, chaîne sur plusieurs lignes, bloc `<script>`…).
public indirect enum LexState: Hashable, Sendable {
    case normal
    /// Dans un commentaire `/* … */`.
    case blockComment
    /// Dans une chaîne sur plusieurs lignes (`"""`, `'''`, `` ` ``).
    case string(quote: UInt16, count: Int)
    /// CSS : profondeur d'accolades (0 = sélecteurs, > 0 = propriétés), commentaire ouvert.
    case css(depth: Int, inComment: Bool)
    /// HTML : dans `<!-- … -->`.
    case htmlComment
    /// HTML : dans une balise ouvrante sur plusieurs lignes. `quote` ≠ 0 : valeur d'attribut ouverte ;
    /// `opens` : 1 = `<script>`, 2 = `<style>`.
    case htmlTag(quote: UInt16, opens: UInt8)
    /// HTML : dans `<script>`, avec l'état du JavaScript.
    case script(LexState)
    /// HTML : dans `<style>`, avec l'état du CSS.
    case style(LexState)
    /// Markdown : dans un bloc de code délimité par ```.
    case fencedCode
}
