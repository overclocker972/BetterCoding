import AppKit

/// Un curseur de l'éditeur : `anchor` reste fixe, `head` bouge quand on étend
/// la sélection (⇧ + flèches).
struct Caret: Equatable {
    var anchor: Int
    var head: Int

    init(anchor: Int, head: Int) {
        self.anchor = anchor
        self.head = head
    }

    init(at location: Int) { self.init(anchor: location, head: location) }

    init(range: NSRange) { self.init(anchor: range.location, head: NSMaxRange(range)) }

    var range: NSRange { NSRange(location: min(anchor, head), length: abs(head - anchor)) }
}

/// Multi-curseurs (TextKit 1).
///
/// La NSTextView ne garde qu'une sélection : celle du curseur « principal ».
/// Les autres vivent dans `carets` et sont dessinés par nous. Les frappes,
/// suppressions et déplacements sont rejoués pour chaque curseur ; toute
/// sélection posée par ailleurs (clic, commande inconnue, annuler…) revient
/// à un seul curseur.
extension CodeNSTextView {
    var hasMultipleCarets: Bool { !carets.isEmpty }

    /// Curseurs actuels ; un seul (la sélection) s'il n'y a pas de multi-curseurs.
    var currentCarets: [Caret] { carets.isEmpty ? [Caret(range: selectedRange())] : carets }

    var currentPrimaryIndex: Int { carets.isEmpty ? 0 : primaryCaret }

    func managingCarets<T>(_ body: () -> T) -> T {
        let previous = isManagingCarets
        isManagingCarets = true
        defer { isManagingCarets = previous }
        return body()
    }

    // MARK: Modèle

    /// Pose les curseurs : tri, fusion de ceux qui se chevauchent, puis sélection
    /// de la vue = curseur principal.
    func setCarets(_ list: [Caret], primary: Int, scroll: Bool = true) {
        guard !list.isEmpty else { return }
        let length = (string as NSString).length
        let clamped = list.map { Caret(anchor: min(max(0, $0.anchor), length), head: min(max(0, $0.head), length)) }
        let order = clamped.indices.sorted {
            let a = clamped[$0].range, b = clamped[$1].range
            return a.location != b.location ? a.location < b.location : a.length < b.length
        }
        var merged: [Caret] = []
        var primaryIndex = 0
        for index in order {
            let caret = clamped[index]
            if let last = merged.last {
                let previous = last.range, current = caret.range
                let overlaps = current.location < NSMaxRange(previous)
                    || current.location == previous.location
                    || (current.length == 0 && current.location == NSMaxRange(previous))
                if overlaps {
                    let union = NSUnionRange(previous, current)
                    merged[merged.count - 1] = last.head >= last.anchor
                        ? Caret(anchor: union.location, head: NSMaxRange(union))
                        : Caret(anchor: NSMaxRange(union), head: union.location)
                    if index == primary { primaryIndex = merged.count - 1 }
                    continue
                }
            }
            merged.append(caret)
            if index == primary { primaryIndex = merged.count - 1 }
        }

        let oldSelection = selectedRange()
        managingCarets {
            if merged.count == 1 {
                carets = []
                primaryCaret = 0
            } else {
                carets = merged
                primaryCaret = primaryIndex
            }
            setSelectedRange(merged[primaryIndex].range)
        }
        if scroll { scrollRangeToVisible(merged[primaryIndex].range) }
        setNeedsDisplay(visibleRect)
        NotificationCenter.default.post(
            name: NSTextView.didChangeSelectionNotification, object: self,
            userInfo: ["NSOldSelectedCharacterRange": NSValue(range: oldSelection)]
        )
    }

    /// Revient à un seul curseur (le principal).
    func collapseCarets() {
        guard hasMultipleCarets else { return }
        let primary = carets[primaryCaret]
        setCarets([primary], primary: 0)
    }

    /// Une modification du texte faite hors de `applyEdits` (texte marqué…) :
    /// les autres curseurs placés après glissent d'autant.
    func shiftCarets(for range: NSRange, replacement: String?) {
        guard hasMultipleCarets, !isMultiEditing, let replacement else { return }
        let delta = (replacement as NSString).length - range.length
        guard delta != 0 else { return }
        for index in carets.indices where index != primaryCaret {
            if carets[index].anchor >= NSMaxRange(range) { carets[index].anchor += delta }
            if carets[index].head >= NSMaxRange(range) { carets[index].head += delta }
        }
    }

    /// Curseurs encore valides pour le texte actuel (sinon on revient à un seul).
    private func validCarets() -> [Caret]? {
        let length = (string as NSString).length
        guard hasMultipleCarets else { return nil }
        guard carets.allSatisfy({ NSMaxRange($0.range) <= length }) else {
            carets = []
            return nil
        }
        return carets
    }

    // MARK: Modifications

    /// Remplace plusieurs plages d'un coup (une seule étape d'annulation) ;
    /// chaque curseur se place ensuite après son texte inséré.
    func applyEdits(_ edits: [(range: NSRange, text: String)], primary: Int) {
        guard let storage = textStorage, !edits.isEmpty else { return }
        let order = edits.indices.sorted {
            let a = edits[$0].range, b = edits[$1].range
            return a.location != b.location ? a.location < b.location : a.length < b.length
        }
        isMultiEditing = true
        defer { isMultiEditing = false }
        var newCarets = [Caret](repeating: Caret(at: 0), count: edits.count)
        let accepted: Bool = managingCarets {
            guard shouldChangeText(
                inRanges: order.map { NSValue(range: edits[$0].range) },
                replacementStrings: order.map { edits[$0].text }
            ) else { return false }
            storage.beginEditing()
            for index in order.reversed() {
                storage.replaceCharacters(in: edits[index].range, with: edits[index].text)
            }
            storage.endEditing()
            var delta = 0
            for index in order {
                let edit = edits[index]
                let inserted = (edit.text as NSString).length
                newCarets[index] = Caret(at: edit.range.location + delta + inserted)
                delta += inserted - edit.range.length
            }
            setSelectedRange(newCarets[primary].range)
            didChangeText()
            return true
        }
        guard accepted else { return }
        setCarets(newCarets, primary: primary)
    }

    /// Même texte inséré à chaque curseur (`primaryRange` : plage remplacée pour
    /// le curseur principal, par exemple le texte marqué d'une touche morte).
    func insertAtCarets(_ text: String, primaryRange: NSRange? = nil) {
        guard let list = validCarets() else { return }
        var ranges = list.map(\.range)
        if let primaryRange { ranges[primaryCaret] = primaryRange }
        applyEdits(ranges.map { ($0, text) }, primary: primaryCaret)
    }

    // MARK: Commandes clavier

    /// Déplacements rejoués pour chaque curseur ; `nil` = commande non gérée.
    private static let deleteMoves: [String: String] = [
        "deleteBackward:": "moveBackward:",
        "deleteBackwardByDecomposingPreviousCharacter:": "moveBackward:",
        "deleteForward:": "moveForward:",
        "deleteWordBackward:": "moveWordBackward:",
        "deleteWordForward:": "moveWordForward:",
        "deleteToBeginningOfLine:": "moveToBeginningOfLine:",
        "deleteToEndOfLine:": "moveToEndOfLine:",
        "deleteToBeginningOfParagraph:": "moveToBeginningOfParagraph:",
        "deleteToEndOfParagraph:": "moveToEndOfParagraph:",
    ]

    private static let documentMoves: Set<String> = [
        "moveToBeginningOfDocument:", "moveToEndOfDocument:",
        "moveToBeginningOfDocumentAndModifySelection:", "moveToEndOfDocumentAndModifySelection:",
    ]

    /// Gère une commande clavier avec plusieurs curseurs. Renvoie `false` si la
    /// commande doit passer à la NSTextView (après retour à un seul curseur).
    func handleMultiCaretCommand(_ selector: Selector) -> Bool {
        guard let list = validCarets() else { return false }
        let name = NSStringFromSelector(selector)

        if name == "cancelOperation:" || name == "complete:" {
            collapseCarets()
            return true
        }
        if name.hasPrefix("insert") {
            // insertNewline:, insertTab:… : nos redéfinitions gèrent tous les curseurs.
            _ = perform(selector, with: nil)
            return true
        }
        if name.hasPrefix("scroll") || name == "centerSelectionInVisibleArea:" {
            return false
        }
        if let move = Self.deleteMoves[name] {
            let moveSelector = NSSelectorFromString(move)
            let edits = list.map { caret -> (range: NSRange, text: String) in
                if caret.range.length > 0 { return (caret.range, "") }
                let target = simulate(moveSelector, from: NSRange(location: caret.head, length: 0)).location
                let range = NSRange(location: min(target, caret.head), length: abs(target - caret.head))
                return (range, "")
            }
            // Deux suppressions qui se chevauchent : on les réunit.
            applyEdits(mergedEdits(edits), primary: primaryCaret)
            return true
        }
        if name.hasPrefix("move"), !Self.documentMoves.contains(name) {
            let suffix = "AndModifySelection:"
            if name.hasSuffix(suffix) {
                let simple = NSSelectorFromString(String(name.dropLast(suffix.count)) + ":")
                guard responds(to: simple) else { return false }
                let moved = list.map { caret in
                    Caret(anchor: caret.anchor,
                          head: simulate(simple, from: NSRange(location: caret.head, length: 0)).location)
                }
                setCarets(moved, primary: primaryCaret)
            } else {
                let moved = list.map { Caret(at: simulate(selector, from: $0.range).location) }
                setCarets(moved, primary: primaryCaret)
            }
            return true
        }
        collapseCarets()
        return false
    }

    /// Fusionne des plages à remplacer qui se chevauchent (le principal suit).
    private func mergedEdits(_ edits: [(range: NSRange, text: String)]) -> [(range: NSRange, text: String)] {
        var result = edits
        for index in result.indices {
            for other in result.indices where other < index {
                let a = result[other].range, b = result[index].range
                if a.length > 0, b.length > 0, NSIntersectionRange(a, b).length > 0 {
                    let union = NSUnionRange(a, b)
                    result[other].range = NSRange(location: union.location, length: 0)
                    result[index].range = union
                }
            }
        }
        return result
    }

    /// Joue un déplacement de la NSTextView depuis `range` et renvoie la sélection obtenue.
    private func simulate(_ selector: Selector, from range: NSRange) -> NSRange {
        managingCarets {
            setSelectedRange(range)
            _ = perform(selector, with: nil)
            return selectedRange()
        }
    }

    /// Texte inséré par Entrée à `location` (reprise de l'indentation, +4 après : { ( [).
    func newlineText(at location: Int) -> String {
        let text = string as NSString
        let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
        let before = text.substring(with: NSRange(location: lineRange.location, length: location - lineRange.location))
        var indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix(":") || trimmed.hasSuffix("{") || trimmed.hasSuffix("(") || trimmed.hasSuffix("[") {
            indent += "    "
        }
        return "\n" + indent
    }

    func insertNewlineAtCarets() {
        guard let list = validCarets() else { return }
        applyEdits(list.map { ($0.range, newlineText(at: $0.range.location)) }, primary: primaryCaret)
    }

    // MARK: Souris

    /// ⌥-clic : ajoute un curseur, ou retire celui qui est déjà là.
    func toggleCaret(at location: Int) {
        var list = currentCarets
        if list.count > 1, let existing = list.firstIndex(where: { $0.range.length == 0 && $0.head == location }) {
            list.remove(at: existing)
            setCarets(list, primary: list.count - 1, scroll: false)
            return
        }
        list.append(Caret(at: location))
        setCarets(list, primary: list.count - 1, scroll: false)
    }

    // MARK: Dessin

    private func caretRects(for range: NSRange) -> [NSRect] {
        guard let layoutManager, let container = textContainer else { return [] }
        var count = 0
        guard let rects = layoutManager.rectArray(
            forCharacterRange: range, withinSelectedCharacterRange: range, in: container, rectCount: &count
        ) else { return [] }
        let origin = textContainerOrigin
        return (0..<count).map { rects[$0].offsetBy(dx: origin.x, dy: origin.y) }
    }

    /// Sélections des curseurs secondaires (sous le texte).
    func drawExtraSelections(in dirtyRect: NSRect) {
        guard let list = validCarets() else { return }
        let isActive = window?.isKeyWindow == true && window?.firstResponder === self
        (isActive ? NSColor.selectedTextBackgroundColor : NSColor.unemphasizedSelectedTextBackgroundColor).setFill()
        for (index, caret) in list.enumerated() where index != primaryCaret && caret.range.length > 0 {
            for rect in caretRects(for: caret.range) where rect.intersects(dirtyRect) {
                rect.fill()
            }
        }
    }

    /// Curseurs secondaires (fixes, sans clignotement).
    func drawExtraCarets(in dirtyRect: NSRect) {
        guard let list = validCarets(), window?.firstResponder === self else { return }
        insertionPointColor.setFill()
        for (index, caret) in list.enumerated() where index != primaryCaret && caret.range.length == 0 {
            guard let rect = caretRects(for: caret.range).first else { continue }
            let bar = NSRect(x: rect.minX - 0.5, y: rect.minY, width: 2, height: rect.height)
            if bar.intersects(dirtyRect) { bar.fill() }
        }
    }

    // MARK: Presse-papiers

    func copyCarets() -> Bool {
        guard let list = validCarets() else { return false }
        let text = string as NSString
        let parts = list.filter { $0.range.length > 0 }.map { text.substring(with: $0.range) }
        guard !parts.isEmpty else { return true }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(parts.joined(separator: "\n"), forType: .string)
        return true
    }

    func cutCarets() -> Bool {
        guard let list = validCarets() else { return false }
        _ = copyCarets()
        applyEdits(list.map { ($0.range, "") }, primary: primaryCaret)
        return true
    }

    /// Collage : une ligne par curseur si le nombre correspond, sinon tout à chaque curseur.
    func pasteCarets() -> Bool {
        guard let list = validCarets() else { return false }
        guard let pasted = NSPasteboard.general.string(forType: .string) else { return true }
        var lines = pasted.components(separatedBy: "\n")
        if lines.count == list.count + 1, lines.last == "" { lines.removeLast() }
        let edits = list.enumerated().map { index, caret in
            (caret.range, lines.count == list.count ? lines[index] : pasted)
        }
        applyEdits(edits, primary: primaryCaret)
        return true
    }

    // MARK: Commandes (menu Éditeur › Curseurs)

    private func wordRange(at location: Int) -> NSRange {
        selectionRange(forProposedRange: NSRange(location: location, length: 0), granularity: .selectByWord)
    }

    /// ⌘D : sélectionne le mot sous le curseur, puis l'occurrence suivante.
    @objc func selectNextOccurrence(_ sender: Any?) {
        var list = currentCarets
        let primaryIndex = currentPrimaryIndex
        let text = string as NSString
        if list[primaryIndex].range.length == 0 {
            list = list.map { $0.range.length == 0 ? Caret(range: wordRange(at: $0.head)) : $0 }
            guard list[primaryIndex].range.length > 0 else { NSSound.beep(); return }
            setCarets(list, primary: primaryIndex)
            return
        }
        let needle = text.substring(with: list[primaryIndex].range)
        let taken = Set(list.map(\.range.location))
        var start = NSMaxRange(list[primaryIndex].range)
        var wrapped = false
        while true {
            let searchRange = wrapped
                ? NSRange(location: start, length: NSMaxRange(list[primaryIndex].range) - start)
                : NSRange(location: start, length: text.length - start)
            let found = searchRange.length >= 0 ? text.range(of: needle, options: [], range: searchRange) : NSRange(location: NSNotFound, length: 0)
            if found.location == NSNotFound {
                if wrapped { NSSound.beep(); return }
                wrapped = true
                start = 0
                continue
            }
            if taken.contains(found.location) {
                start = NSMaxRange(found)
                continue
            }
            list.append(Caret(range: found))
            setCarets(list, primary: list.count - 1)
            return
        }
    }

    /// ⇧⌘L : un curseur sur chaque occurrence du texte sélectionné (ou du mot).
    @objc func selectAllOccurrences(_ sender: Any?) {
        let text = string as NSString
        var selection = currentCarets[currentPrimaryIndex].range
        if selection.length == 0 { selection = wordRange(at: selection.location) }
        guard selection.length > 0 else { NSSound.beep(); return }
        let needle = text.substring(with: selection)
        var found: [Caret] = []
        var primary = 0
        var start = 0
        while start < text.length {
            let range = text.range(of: needle, options: [], range: NSRange(location: start, length: text.length - start))
            if range.location == NSNotFound { break }
            if range.location == selection.location { primary = found.count }
            found.append(Caret(range: range))
            start = NSMaxRange(range)
        }
        guard !found.isEmpty else { NSSound.beep(); return }
        setCarets(found, primary: primary)
    }

    @objc func addCaretAbove(_ sender: Any?) { addCaret(vertically: #selector(moveUp(_:)), above: true) }

    @objc func addCaretBelow(_ sender: Any?) { addCaret(vertically: #selector(moveDown(_:)), above: false) }

    /// Ajoute un curseur sur la ligne au-dessus du premier (ou en dessous du dernier).
    private func addCaret(vertically selector: Selector, above: Bool) {
        let list = currentCarets
        guard let edge = above ? list.min(by: { $0.head < $1.head }) : list.max(by: { $0.head < $1.head }) else { return }
        let text = string as NSString
        let target = simulate(selector, from: NSRange(location: edge.head, length: 0)).location
        let sameLine = text.lineRange(for: NSRange(location: min(target, text.length), length: 0)).location
            == text.lineRange(for: NSRange(location: min(edge.head, text.length), length: 0)).location
        if sameLine {
            setCarets(list, primary: currentPrimaryIndex)
            NSSound.beep()
            return
        }
        setCarets(list + [Caret(at: target)], primary: list.count)
    }
}
