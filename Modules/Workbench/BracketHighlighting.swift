import AppKit
import Core

extension NSAttributedString.Key {
    /// Posé par la coloration syntaxique sur les chaînes et les commentaires :
    /// les accolades qui s'y trouvent ne comptent pas.
    static let codeInert = NSAttributedString.Key("BetterCoding.codeInert")
}

/// Accolades colorées par niveau (attributs temporaires du layout manager, sans
/// toucher au texte ni à l'annulation) et cadre autour de la paire sous le curseur.
extension CodeNSTextView {
    /// Au-delà, on ne colore plus (fichier énorme) ; le cadre de la paire reste.
    static let maxColoredBrackets = 30_000

    /// Recalcul groupé : une seule fois après une série de modifications.
    func scheduleBracketUpdate() {
        guard !bracketUpdatePending else { return }
        bracketUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.updateBrackets() }
        }
    }

    /// Réanalyse toutes les accolades et repeint leurs couleurs.
    func updateBrackets() {
        bracketUpdatePending = false
        guard let storage = textStorage, let layoutManager else { return }
        let all = NSRange(location: 0, length: storage.length)
        var inert: [NSRange] = []
        if all.length > 0, all.length <= BracketPairs.maxLength {
            storage.enumerateAttribute(.codeInert, in: all) { value, range, _ in
                guard value != nil else { return }
                if let last = inert.last, NSMaxRange(last) == range.location {
                    inert[inert.count - 1].length += range.length
                } else {
                    inert.append(range)
                }
            }
        }
        brackets = BracketPairs.scan(storage.string as NSString, inert: inert)

        if all.length > 0 { layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all) }
        let language = (storage.delegate as? SyntaxHighlighter)?.language ?? .plain
        if colorsBrackets, language != .plain, language != .markdown, brackets.count <= Self.maxColoredBrackets {
            for bracket in brackets {
                layoutManager.addTemporaryAttribute(
                    .foregroundColor,
                    value: Self.bracketColor(depth: bracket.depth),
                    forCharacterRange: NSRange(location: bracket.location, length: 1)
                )
            }
        }
        updateBracketMatch()
    }

    /// Paire à encadrer selon le curseur (aucune s'il y a une sélection ou plusieurs curseurs).
    func updateBracketMatch() {
        var match: [Int] = []
        let selection = selectedRange()
        if !bracketUpdatePending, carets.count <= 1, selection.length == 0,
           let pair = BracketPairs.match(at: selection.location, in: brackets) {
            match = [pair.0, pair.1]
        }
        guard match != bracketMatch else { return }
        let old = bracketMatch
        bracketMatch = match
        for location in old + match { invalidateBracketRect(at: location) }
    }

    func drawBracketMatch(in dirtyRect: NSRect) {
        guard !bracketMatch.isEmpty, let layoutManager, let textContainer else { return }
        let length = (string as NSString).length
        let fill = NSColor.secondaryLabelColor.withAlphaComponent(0.14)
        let stroke = NSColor.secondaryLabelColor.withAlphaComponent(0.55)
        for location in bracketMatch where location < length {
            let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: location, length: 1), actualCharacterRange: nil)
            guard glyphs.length > 0 else { continue }
            var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            rect.origin.x += textContainerOrigin.x
            rect.origin.y += textContainerOrigin.y
            guard rect.intersects(dirtyRect) else { continue }
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
            fill.setFill()
            path.fill()
            stroke.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }

    private func invalidateBracketRect(at location: Int) {
        guard let layoutManager, let textContainer, location < (string as NSString).length else { return }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: location, length: 1), actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        setNeedsDisplay(rect.insetBy(dx: -2, dy: -2))
    }

    // MARK: Couleurs (celles de VS Code, clair / sombre)

    private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    static let bracketLevelColors: [NSColor] = [
        dynamic(light: 0x0431FA, dark: 0xFFD700),
        dynamic(light: 0x319331, dark: 0xDA70D6),
        dynamic(light: 0x7B3814, dark: 0x179FFF),
    ]
    static let unmatchedBracketColor = dynamic(light: 0xE51400, dark: 0xFF5555)

    static func bracketColor(depth: Int) -> NSColor {
        depth < 0 ? unmatchedBracketColor : bracketLevelColors[depth % bracketLevelColors.count]
    }
}
