import AppKit
import Core

/// Repli de code (TextKit 1).
///
/// Une zone repliée porte l'attribut `.codeFolded` sur ses caractères cachés
/// (`FoldRegion.hiddenRange`) : l'attribut suit tout seul les modifications du
/// texte, c'est la seule source de vérité. Le délégué du layout manager rend ces
/// caractères invisibles (glyphes nuls, retours à la ligne sans effet) : l'en-tête
/// et le corps tiennent alors sur une seule ligne, suivie d'une pastille « ⋯ ».
extension NSAttributedString.Key {
    static let codeFolded = NSAttributedString.Key("BetterCoding.codeFolded")
}

/// Rend invisibles les caractères repliés.
final class FoldingLayoutDelegate: NSObject, NSLayoutManagerDelegate {
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard let storage = layoutManager.textStorage, glyphRange.length > 0 else { return 0 }
        let first = charIndexes[0]
        let last = charIndexes[glyphRange.length - 1]
        let span = NSRange(location: first, length: last - first + 1)
        var anyHidden = false
        storage.enumerateAttribute(.codeFolded, in: span) { value, _, stop in
            if value != nil { anyHidden = true; stop.pointee = true }
        }
        guard anyHidden else { return 0 }

        var properties = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
        var effective = NSRange(location: NSNotFound, length: 0)
        var hidden = false
        for index in 0..<glyphRange.length {
            let character = charIndexes[index]
            if !NSLocationInRange(character, effective) {
                hidden = storage.attribute(.codeFolded, at: character, longestEffectiveRange: &effective, in: span) != nil
            }
            if hidden { properties[index] = .null }
        }
        properties.withUnsafeBufferPointer { buffer in
            layoutManager.setGlyphs(
                glyphs, properties: buffer.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange
            )
        }
        return glyphRange.length
    }

    /// Un retour à la ligne caché ne coupe pas la ligne.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        if let storage = layoutManager.textStorage, charIndex < storage.length,
           storage.attribute(.codeFolded, at: charIndex, effectiveRange: nil) != nil {
            return .zeroAdvancement
        }
        return action
    }

    /// Sécurité : une ligne entièrement cachée ne prend aucune hauteur.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard let storage = layoutManager.textStorage, glyphRange.length > 0 else { return false }
        let chars = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard chars.length > 0, NSMaxRange(chars) <= storage.length else { return false }
        var effective = NSRange()
        guard storage.attribute(.codeFolded, at: chars.location, longestEffectiveRange: &effective, in: chars) != nil,
              NSEqualRanges(effective, chars) else { return false }
        lineFragmentRect.pointee.size.height = 0
        lineFragmentUsedRect.pointee.size.height = 0
        return true
    }
}

extension CodeNSTextView {
    // MARK: Zones

    /// Zones repliables du texte courant (calculées à la demande, gardées en cache).
    var foldRegions: [FoldRegion] {
        if let cached = foldRegionCache { return cached }
        let regions = FoldRanges.regions(in: string as NSString)
        foldRegionCache = regions
        foldRegionsByLine = Dictionary(regions.map { ($0.startLine, $0) }, uniquingKeysWith: { first, _ in first })
        return regions
    }

    /// Zone dont l'en-tête est la ligne donnée (0…).
    func foldRegion(headerLine line: Int) -> FoldRegion? {
        _ = foldRegions
        return foldRegionsByLine[line]
    }

    func invalidateFoldRegions() {
        foldRegionCache = nil
        foldRegionsByLine = [:]
    }

    func isFolded(_ region: FoldRegion) -> Bool {
        guard let storage = textStorage, region.headerEnd < storage.length else { return false }
        return storage.attribute(.codeFolded, at: region.headerEnd, effectiveRange: nil) != nil
    }

    /// Plages repliées qui touchent `range` (en entier, même hors de `range`).
    func foldedRuns(touching range: NSRange) -> [NSRange] {
        guard let storage = textStorage, storage.length > 0 else { return [] }
        let start = max(0, range.location - 1)
        let end = min(storage.length, NSMaxRange(range) + 1)
        var runs: [NSRange] = []
        var location = start
        while location < end {
            var run = NSRange()
            let value = storage.attribute(.codeFolded, at: location, longestEffectiveRange: &run,
                                          in: NSRange(location: 0, length: storage.length))
            if value != nil {
                // Une position est « dans » le repli de location+1 à la fin incluse :
                // le curseur juste avant reste visible, juste après non.
                let touches = range.length == 0
                    ? range.location > run.location && range.location <= NSMaxRange(run)
                    : range.location < NSMaxRange(run) && NSMaxRange(range) > run.location
                if touches { runs.append(run) }
            }
            location = max(NSMaxRange(run), location + 1)
        }
        return runs
    }

    // MARK: Replier / déplier

    func fold(_ region: FoldRegion) {
        guard let storage = textStorage, NSMaxRange(region.hiddenRange) <= storage.length, region.hiddenRange.length > 0 else { return }
        // Le curseur ne doit pas rester dans le texte caché.
        let selection = selectedRange()
        if NSMaxRange(selection) > region.headerEnd, selection.location <= region.bodyEnd {
            setSelectedRange(NSRange(location: region.headerEnd, length: 0))
        }
        storage.addAttribute(.codeFolded, value: true, range: region.hiddenRange)
        refreshFoldLayout(around: region.hiddenRange)
    }

    func unfold(run: NSRange) {
        guard let storage = textStorage, NSMaxRange(run) <= storage.length else { return }
        storage.removeAttribute(.codeFolded, range: run)
        refreshFoldLayout(around: run)
    }

    func toggleFold(_ region: FoldRegion) {
        if isFolded(region) {
            unfold(run: foldedRuns(touching: NSRange(location: region.headerEnd, length: 1)).first ?? region.hiddenRange)
        } else {
            fold(region)
        }
    }

    func unfoldAllRuns() {
        guard let storage = textStorage, storage.length > 0 else { return }
        let all = NSRange(location: 0, length: storage.length)
        storage.removeAttribute(.codeFolded, range: all)
        refreshFoldLayout(around: all)
    }

    private func refreshFoldLayout(around range: NSRange) {
        guard let layoutManager, let storage = textStorage else { return }
        let text = storage.string as NSString
        let start = text.lineRange(for: NSRange(location: min(range.location, text.length), length: 0)).location
        let end = min(text.length, NSMaxRange(range) + 1)
        let lines = NSRange(location: start, length: end - start)
        layoutManager.invalidateGlyphs(forCharacterRange: lines, changeInLength: 0, actualCharacterRange: nil)
        layoutManager.invalidateLayout(forCharacterRange: lines, actualCharacterRange: nil)
        needsDisplay = true
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    // MARK: Commandes (menu Éditeur)

    /// Zone la plus intérieure qui contient la ligne du curseur.
    private func regionAtCursor() -> FoldRegion? {
        let location = selectedRange().location
        return foldRegions.last { $0.headerStart <= location && location <= $0.bodyEnd }
    }

    @objc func foldAtCursor(_ sender: Any?) {
        guard let region = regionAtCursor() else { NSSound.beep(); return }
        if !isFolded(region) { fold(region) }
    }

    @objc func unfoldAtCursor(_ sender: Any?) {
        let text = string as NSString
        let line = text.lineRange(for: NSRange(location: min(selectedRange().location, text.length), length: 0))
        let runs = foldedRuns(touching: line)
        if runs.isEmpty { NSSound.beep(); return }
        runs.forEach { unfold(run: $0) }
    }

    @objc func foldAll(_ sender: Any?) {
        // Seulement les zones de premier niveau : elles contiennent les autres.
        var coveredUntil = -1
        for region in foldRegions where region.headerStart > coveredUntil {
            fold(region)
            coveredUntil = region.bodyEnd
        }
    }

    @objc func unfoldAll(_ sender: Any?) { unfoldAllRuns() }

    // MARK: Pastilles « ⋯ »

    /// Rectangles des pastilles visibles (coordonnées de la vue) et plage repliée.
    func foldPills(in rect: NSRect) -> [(rect: NSRect, run: NSRange)] {
        guard let layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return [] }
        let origin = textContainerOrigin
        let glyphs = layoutManager.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let chars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        guard chars.length > 0 else { return [] }
        let font = self.font ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        let width = ceil(font.maximumAdvancement.width * 2.2)
        var pills: [(NSRect, NSRange)] = []
        storage.enumerateAttribute(.codeFolded, in: chars) { value, range, _ in
            guard value != nil, range.location > 0 else { return }
            var run = NSRange()
            storage.attribute(.codeFolded, at: range.location, longestEffectiveRange: &run,
                              in: NSRange(location: 0, length: storage.length))
            guard run.location == range.location else { return }
            let previous = layoutManager.glyphIndexForCharacter(at: run.location - 1)
            let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: previous, length: 1), in: container)
            let line = layoutManager.lineFragmentUsedRect(forGlyphAt: previous, effectiveRange: nil)
            let height = min(line.height - 4, font.ascender - font.descender + 2)
            let pill = NSRect(
                x: glyphRect.maxX + origin.x + 6,
                y: line.minY + origin.y + (line.height - height) / 2,
                width: width,
                height: height
            )
            pills.append((pill, run))
        }
        return pills
    }

    func drawFoldPills(in rect: NSRect) {
        let pills = foldPills(in: rect)
        guard !pills.isEmpty else { return }
        let font = self.font ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: font.pointSize * 0.9, weight: .bold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let label = NSAttributedString(string: "⋯", attributes: attributes)
        let size = label.size()
        for pill in pills {
            let path = NSBezierPath(roundedRect: pill.rect, xRadius: pill.rect.height / 2, yRadius: pill.rect.height / 2)
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            path.fill()
            label.draw(at: NSPoint(x: pill.rect.midX - size.width / 2, y: pill.rect.midY - size.height / 2))
        }
    }

    // MARK: Garde-fous

    /// Déplace un curseur que l'utilisateur (clavier ou souris dans l'éditeur)
    /// fait tomber dans un texte caché : juste avant ou juste après le repli.
    /// Un déplacement venu d'ailleurs (aller à une erreur…) déplie à la place.
    func adjustedForFolds(_ ranges: [NSValue], previous: NSRange) -> [NSValue] {
        guard let storage = textStorage, storage.length > 0, let event = NSApp?.currentEvent, event.window === window else {
            return ranges
        }
        let fromMouse: Bool
        switch event.type {
        case .keyDown:
            guard window?.firstResponder === self else { return ranges }
            fromMouse = false
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp:
            guard visibleRect.contains(convert(event.locationInWindow, from: nil)) else { return ranges }
            fromMouse = true
        default:
            return ranges
        }
        return ranges.map { value in
            let range = value.rangeValue
            guard range.length == 0, let run = foldedRuns(touching: range).first else { return value }
            let forward = !fromMouse && range.location > previous.location
            if forward {
                // Saute le repli : début de la ligne suivante.
                let text = storage.string as NSString
                let next = NSMaxRange(run) < text.length
                    ? NSMaxRange(text.lineRange(for: NSRange(location: NSMaxRange(run), length: 0)))
                    : text.length
                return NSValue(range: NSRange(location: next, length: 0))
            }
            return NSValue(range: NSRange(location: run.location, length: 0))
        }
    }

    /// Déplie avant une modification du texte les replis qu'elle touche, y compris
    /// une saisie juste à la fin de l'en-tête (sinon le repli glisserait).
    func unfoldRuns(affectedBy range: NSRange) {
        var runs = foldedRuns(touching: range)
        if range.length == 0 { runs += foldedRuns(touching: NSRange(location: range.location, length: 1)) }
        var seen = Set<Int>()
        for run in runs where seen.insert(run.location).inserted { unfold(run: run) }
    }

    /// Déplie les zones qu'une sélection coupe en partie (recherche, aller à la ligne…).
    func unfoldPartiallySelectedRuns() {
        for value in selectedRanges {
            let range = value.rangeValue
            for run in foldedRuns(touching: range) {
                let contains = range.length > 0 && range.location <= run.location && NSMaxRange(range) >= NSMaxRange(run)
                if !contains { unfold(run: run) }
            }
        }
    }
}
