import AppKit

/// Survol d'un symbole : après un court arrêt de la souris sur un mot, le serveur de langage
/// donne son type et sa documentation, affichés dans une bulle sous le mot.
/// La bulle se ferme dès que la souris quitte le mot, qu'on tape ou qu'on fait défiler.
extension CodeNSTextView {
    static let symbolHoverDelay: Duration = .milliseconds(700)

    /// Mot (lettres, chiffres, _) qui contient ce caractère, nil si ce n'est pas un identifiant.
    func identifierRange(at index: Int) -> NSRange? {
        let text = string as NSString
        guard index >= 0, index < text.length else { return nil }
        func isIdentifier(_ unit: unichar) -> Bool {
            guard let scalar = UnicodeScalar(unit) else { return false }
            return scalar == "_" || CharacterSet.alphanumerics.contains(scalar)
        }
        guard isIdentifier(text.character(at: index)) else { return nil }
        var start = index
        var end = index + 1
        while start > 0, isIdentifier(text.character(at: start - 1)) { start -= 1 }
        while end < text.length, isIdentifier(text.character(at: end)) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    /// Appelé à chaque mouvement de souris dans le texte.
    func updateSymbolHover(at point: NSPoint) {
        guard onSymbolHover != nil, !hasMarkedText(),
              let index = characterIndex(under: point), let word = identifierRange(at: index) else {
            dismissSymbolHover()
            return
        }
        // Toujours sur le même mot : la bulle (ou l'attente) continue.
        if word == symbolHoverWord { return }
        dismissSymbolHover()
        symbolHoverWord = word
        symbolHoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.symbolHoverDelay)
            guard !Task.isCancelled, let self, let request = self.onSymbolHover else { return }
            let text = await request(word.location)
            guard !Task.isCancelled, self.symbolHoverWord == word, let text, self.window != nil else { return }
            self.showSymbolHover(text, for: word)
        }
    }

    func dismissSymbolHover() {
        symbolHoverTask?.cancel()
        symbolHoverTask = nil
        symbolHoverWord = nil
        if let popover = symbolHoverPopover {
            symbolHoverPopover = nil
            popover.close()
        }
    }

    private func showSymbolHover(_ text: String, for word: NSRange) {
        guard let layoutManager, let textContainer else { return }
        let glyphs = layoutManager.glyphRange(forCharacterRange: word, actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        guard visibleRect.intersects(rect) else { return }

        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = Self.symbolHoverText(text, fontSize: font?.pointSize ?? 13)
        label.isSelectable = true
        label.maximumNumberOfLines = 24
        label.lineBreakMode = .byWordWrapping
        label.preferredMaxLayoutWidth = 520
        let size = label.sizeThatFits(NSSize(width: 520, height: CGFloat.greatestFiniteMagnitude))
        label.frame = NSRect(x: 10, y: 8, width: min(520, ceil(size.width)), height: min(420, ceil(size.height)))

        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: label.frame.width + 20, height: label.frame.height + 16))
        content.view.addSubview(label)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = content
        popover.contentSize = content.view.frame.size
        symbolHoverPopover = popover
        popover.show(relativeTo: rect, of: self, preferredEdge: .maxY)
    }

    /// Texte de la bulle : les blocs ``` sont en police à chasse fixe, le reste en police normale.
    static func symbolHoverText(_ text: String, fontSize: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let code: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]
        let prose: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: max(11, fontSize - 1)),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        var inCode = false
        var lines: [(String, Bool)] = []
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inCode.toggle()
                continue
            }
            lines.append((line, inCode))
        }
        // Lignes vides en trop au début et à la fin.
        while let first = lines.first, first.0.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        while let last = lines.last, last.0.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        for (offset, line) in lines.enumerated() {
            if offset > 0 { result.append(NSAttributedString(string: "\n")) }
            result.append(NSAttributedString(string: line.0, attributes: line.1 ? code : prose))
        }
        return result
    }
}
