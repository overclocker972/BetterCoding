import AppKit
import Core

/// Coloration syntaxique de l'éditeur, branchée sur `IncrementalSyntax` (Core).
///
/// À chaque frappe, seules les lignes touchées sont réanalysées, plus les
/// suivantes tant que l'état change (ouverture d'un commentaire, d'une chaîne
/// sur plusieurs lignes…). Les gros fichiers restent donc fluides.
@MainActor
final class SyntaxHighlighter: NSObject, @MainActor NSTextStorageDelegate {
    var language: SyntaxLanguage = .plain {
        didSet {
            guard language != oldValue else { return }
            syntax = IncrementalSyntax(language: language)
            needsFullPass = true
        }
    }
    var font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    /// Vrai quand tout le texte doit être réanalysé (langage changé).
    private(set) var needsFullPass = true
    private var syntax = IncrementalSyntax(language: .plain)
    /// Appelé après chaque recoloration (les accolades se recalculent ensuite, hors édition).
    var onRepaint: (() -> Void)?

    func highlightAll(_ storage: NSTextStorage?) {
        guard let storage else { return }
        needsFullPass = false
        storage.beginEditing()
        storage.addAttribute(.font, value: font, range: NSRange(location: 0, length: storage.length))
        syntax.reset(text: storage.string as NSString) { start, length, tokens in
            Self.paint(storage, start: start, length: length, tokens: tokens)
        }
        storage.endEditing()
        onRepaint?()
    }

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        if needsFullPass {
            highlightAll(textStorage)
            return
        }
        textStorage.beginEditing()
        if editedRange.length > 0 {
            textStorage.addAttribute(.font, value: font, range: editedRange)
            // Un texte tapé ou rétabli (annuler) ne doit jamais naître replié.
            textStorage.removeAttribute(.codeFolded, range: editedRange)
        }
        syntax.edit(text: textStorage.string as NSString, editedRange: editedRange, delta: delta) { start, length, tokens in
            Self.paint(textStorage, start: start, length: length, tokens: tokens)
        }
        textStorage.endEditing()
        onRepaint?()
    }

    private static func paint(_ storage: NSTextStorage, start: Int, length: Int, tokens: [SyntaxToken]) {
        guard length > 0 else { return }
        storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: NSRange(location: start, length: length))
        storage.removeAttribute(.codeInert, range: NSRange(location: start, length: length))
        for token in tokens where token.length > 0 {
            let range = NSRange(location: start + token.start, length: token.length)
            storage.addAttribute(.foregroundColor, value: color(for: token.kind), range: range)
            if token.kind == .string || token.kind == .comment {
                storage.addAttribute(.codeInert, value: true, range: range)
            }
        }
    }

    // MARK: Couleurs (proches de celles d'Xcode, clair / sombre)

    private static func color(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    /// Mêmes couleurs que l'export (`CodeTheme.light` / `.dark`, dans Core).
    private static let palette: [SyntaxKind: NSColor] = Dictionary(uniqueKeysWithValues: SyntaxKind.allCases.map {
        ($0, color(light: CodeTheme.light.color(for: $0), dark: CodeTheme.dark.color(for: $0)))
    })

    private static func color(for kind: SyntaxKind) -> NSColor {
        palette[kind] ?? NSColor.textColor
    }
}
