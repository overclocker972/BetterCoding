import AppKit
import Execution

/// Valeurs Python dessinées en gris au bout des lignes (`x = 42  ×5`).
///
/// Rien n'est inséré dans le texte : on dessine par-dessus, après le texte,
/// uniquement pour les lignes visibles et non repliées.
extension CodeNSTextView {
    /// Texte affiché pour une valeur : `x = 42`, suivi de `×N` si la ligne a tourné plusieurs fois.
    static func inlineLabel(for value: InlineValue) -> String {
        value.hits > 1 ? "\(value.text)  ×\(value.hits)" : value.text
    }

    func setInlineValues(_ values: [InlineValue], dimmed: Bool) {
        let byLine = Dictionary(values.map { ($0.line, $0) }, uniquingKeysWith: { _, last in last })
        guard byLine != inlineValuesByLine || dimmed != inlineValuesDimmed else { return }
        inlineValuesByLine = byLine
        inlineValuesDimmed = dimmed
        needsDisplay = true
    }

    func drawInlineValues(in dirtyRect: NSRect) {
        guard !inlineValuesByLine.isEmpty,
              let layoutManager, let container = textContainer, let storage = textStorage,
              let ruler = enclosingScrollView?.verticalRulerView as? LineNumberRuler else { return }
        let text = storage.string as NSString
        let length = text.length
        guard length > 0 else { return }

        let visible = visibleRect.intersection(dirtyRect.insetBy(dx: 0, dy: -40))
        guard !visible.isEmpty else { return }
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let origin = textContainerOrigin

        let baseFont = font ?? .monospacedSystemFont(ofSize: 13, weight: .regular)
        let labelFont = NSFont.monospacedSystemFont(ofSize: max(9, baseFont.pointSize * 0.9), weight: .regular)
        let color = NSColor.secondaryLabelColor.withAlphaComponent(inlineValuesDimmed ? 0.3 : 0.7)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: labelFont, .foregroundColor: color, .paragraphStyle: paragraph,
        ]
        let gap = baseFont.maximumAdvancement.width * 2.5
        let rightEdge = visibleRect.maxX - 8

        var location = text.lineRange(for: NSRange(location: charRange.location, length: 0)).location
        var line = ruler.lineNumber(at: location)
        while location < length, location <= NSMaxRange(charRange) {
            // Texte replié : on saute tout le bloc caché.
            if location > 0, storage.attribute(.codeFolded, at: location - 1, effectiveRange: nil) != nil {
                var run = NSRange()
                _ = storage.attribute(.codeFolded, at: location - 1, longestEffectiveRange: &run,
                                      in: NSRange(location: 0, length: length))
                location = NSMaxRange(run)
                line = ruler.lineNumber(at: location)
                continue
            }
            var contentEnd = 0
            var nextLine = 0
            text.getLineStart(nil, end: &nextLine, contentsEnd: &contentEnd, for: NSRange(location: location, length: 0))
            defer {
                location = nextLine
                line += 1
            }

            guard let value = inlineValuesByLine[line], contentEnd > location else { continue }
            // Ligne d'en-tête d'un bloc replié : la pastille « ⋯ » occupe déjà la fin.
            if let region = foldRegion(headerLine: line - 1), isFolded(region) { continue }

            let lastGlyph = layoutManager.glyphIndexForCharacter(at: contentEnd - 1)
            let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: lastGlyph, length: 1), in: container)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil)
            let x = origin.x + glyphRect.maxX + gap
            let available = rightEdge - x
            guard available > 24 else { continue }

            let label = NSAttributedString(string: Self.inlineLabel(for: value), attributes: attributes)
            let size = label.size()
            let rect = NSRect(
                x: x,
                y: origin.y + fragment.minY + (fragment.height - size.height) / 2,
                width: min(size.width, available),
                height: size.height
            )
            label.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}
