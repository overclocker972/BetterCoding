import AppKit
import LanguageServer

/// Erreurs du serveur de langage soulignées par une vague (rouge : erreur, jaune : avertissement,
/// bleu discret : information). Le message s'affiche en bulle au survol.
///
/// Rien n'est ajouté au texte : on dessine par-dessus, uniquement pour les lignes visibles.
extension CodeNSTextView {
    func setDiagnostics(_ list: [LSPDiagnostic]) {
        guard list != diagnostics else { return }
        diagnostics = list
        needsDisplay = true
        updateDiagnosticToolTip()
    }

    /// Plage de caractères (UTF-16) d'une position LSP, bornée au texte actuel.
    func characterLocation(of position: LSPPosition) -> Int? {
        guard let ruler = enclosingScrollView?.verticalRulerView as? LineNumberRuler else { return nil }
        let text = string as NSString
        guard let start = ruler.lineStart(position.line) else { return text.length }
        var contentEnd = 0
        text.getLineStart(nil, end: nil, contentsEnd: &contentEnd, for: NSRange(location: start, length: 0))
        return min(start + max(0, position.character), contentEnd)
    }

    func characterRange(of diagnostic: LSPDiagnostic) -> NSRange? {
        guard let start = characterLocation(of: diagnostic.range.start),
              let end = characterLocation(of: diagnostic.range.end) else { return nil }
        let length = (string as NSString).length
        if end > start { return NSRange(location: start, length: end - start) }
        // Plage vide : on souligne le caractère touché (ou le précédent en fin de ligne).
        guard length > 0 else { return nil }
        let text = string as NSString
        if start < length, text.character(at: start) != 10 { return NSRange(location: start, length: 1) }
        if start > 0, text.character(at: start - 1) != 10 { return NSRange(location: start - 1, length: 1) }
        return nil
    }

    static func underlineColor(for severity: LSPDiagnostic.Severity) -> NSColor {
        switch severity {
        case .error: .systemRed
        case .warning: .systemYellow
        case .information: .systemBlue.withAlphaComponent(0.7)
        case .hint: .secondaryLabelColor.withAlphaComponent(0.6)
        }
    }

    func drawDiagnostics(in dirtyRect: NSRect) {
        guard !diagnostics.isEmpty, let layoutManager, let container = textContainer, let storage = textStorage else { return }
        let visible = visibleRect.intersection(dirtyRect.insetBy(dx: 0, dy: -20))
        guard !visible.isEmpty else { return }
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        let visibleChars = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let origin = textContainerOrigin
        let length = storage.length

        // Les plus graves en dernier : dessinés par-dessus.
        for diagnostic in diagnostics.sorted(by: { $0.severity > $1.severity }) {
            guard let range = characterRange(of: diagnostic),
                  let shown = range.intersection(visibleChars), shown.length > 0 else { continue }
            if shown.location < length, storage.attribute(.codeFolded, at: shown.location, effectiveRange: nil) != nil { continue }
            let glyphs = layoutManager.glyphRange(forCharacterRange: shown, actualCharacterRange: nil)
            let color = Self.underlineColor(for: diagnostic.severity)
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
            ) { rect, _ in
                let box = rect.offsetBy(dx: origin.x, dy: origin.y)
                guard box.width > 0.5 else { return }
                Self.drawWave(from: box.minX, to: box.maxX, baseline: box.maxY - 1.5, color: color)
            }
        }
    }

    private static func drawWave(from startX: CGFloat, to endX: CGFloat, baseline: CGFloat, color: NSColor) {
        let path = NSBezierPath()
        let step: CGFloat = 2
        let amplitude: CGFloat = 1.2
        var x = startX
        var up = true
        path.move(to: NSPoint(x: x, y: baseline))
        while x < endX {
            x = min(x + step, endX)
            path.line(to: NSPoint(x: x, y: baseline + (up ? -amplitude : amplitude)))
            up.toggle()
        }
        path.lineWidth = 1
        color.setStroke()
        path.stroke()
    }

    /// Diagnostic sous ce caractère (le plus grave si plusieurs).
    func diagnostic(atCharacter index: Int) -> LSPDiagnostic? {
        var best: LSPDiagnostic?
        for diagnostic in diagnostics {
            guard let range = characterRange(of: diagnostic),
                  index >= range.location, index < NSMaxRange(range) else { continue }
            if best == nil || diagnostic.severity < best!.severity { best = diagnostic }
        }
        return best
    }

    /// Caractère sous le pointeur (nil hors du texte).
    func characterIndex(under point: NSPoint) -> Int? {
        guard let layoutManager, let container = textContainer, (string as NSString).length > 0 else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: &fraction)
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        guard rect.insetBy(dx: -1, dy: -1).contains(local) else { return nil }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    /// Bulle du message de l'erreur survolée.
    func updateDiagnosticToolTip(at point: NSPoint? = nil) {
        guard !diagnostics.isEmpty, let point,
              let index = characterIndex(under: point), let diagnostic = diagnostic(atCharacter: index) else {
            if toolTip != nil { toolTip = nil }
            return
        }
        let source = diagnostic.source.map { " (\($0))" } ?? ""
        let message = diagnostic.message + source
        if toolTip != message { toolTip = message }
    }
}
