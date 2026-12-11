import AppKit

/// Texte fantôme de l'autocomplétion IA : affiché en gris après le curseur,
/// accepté avec Tab, effacé par Échap, un clic ou toute autre modification.
extension CodeNSTextView {
    /// Affiche une suggestion à la position du curseur.
    func showGhost(_ text: String, at location: Int) {
        ghostText = text
        ghostLocation = location
        setNeedsDisplay(visibleRect)
    }

    func clearGhost() {
        guard ghostText != nil else { return }
        ghostText = nil
        setNeedsDisplay(visibleRect)
    }

    /// Vrai si la suggestion est visible là où se trouve le curseur.
    var isShowingGhost: Bool {
        ghostText != nil && !hasMultipleCarets && selectedRange() == NSRange(location: ghostLocation, length: 0)
    }

    /// Insère la suggestion (comme une frappe : ⌘Z l'annule). Faux s'il n'y en a pas.
    func acceptGhost() -> Bool {
        guard isShowingGhost, let ghost = ghostText else { return false }
        clearGhost()
        insertText(ghost, replacementRange: selectedRange())
        return true
    }

    /// Frappe d'un caractère qui correspond au début de la suggestion : on garde le reste.
    /// Rend le texte fantôme restant, à réafficher après l'insertion.
    func ghostRemainder(afterTyping typed: String) -> String? {
        guard isShowingGhost, let ghost = ghostText, !typed.isEmpty,
              ghost.hasPrefix(typed), ghost.count > typed.count else { return nil }
        return String(ghost.dropFirst(typed.count))
    }

    func drawGhostText(in dirtyRect: NSRect) {
        guard let ghost = ghostText, let layoutManager, let container = textContainer else { return }
        let text = string as NSString
        let location = ghostLocation
        // La suggestion suit toujours du texte sur la même ligne.
        guard location > 0, location <= text.length, text.character(at: location - 1) != 10 else { return }

        let glyph = layoutManager.glyphIndexForCharacter(at: location - 1)
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let baseline = layoutManager.location(forGlyphAt: glyph).y
        let origin = textContainerOrigin
        let rect = NSRect(x: origin.x + glyphRect.maxX, y: origin.y + fragment.minY + baseline,
                          width: .greatestFiniteMagnitude, height: fragment.height)
        guard rect.minY - fragment.height <= dirtyRect.maxY, rect.minY + fragment.height >= dirtyRect.minY else { return }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? .monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.55),
        ]
        // Sans .usesLineFragmentOrigin, l'origine du rectangle est la ligne de base.
        NSAttributedString(string: ghost, attributes: attributes).draw(with: rect, options: [])
    }
}
