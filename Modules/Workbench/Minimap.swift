import AppKit

/// Conteneur de l'éditeur : la zone de texte (avec sa règle de numéros) à
/// gauche et la minimap à droite.
@MainActor
final class EditorContainerView: NSView {
    let scrollView: NSScrollView
    let minimap: MinimapView
    /// Réglage utilisateur ; la minimap est aussi masquée si l'éditeur est trop étroit.
    var showsMinimap = true {
        didSet { if showsMinimap != oldValue { needsLayout = true } }
    }

    static let minimapWidth: CGFloat = 96
    private static let minimumEditorWidth: CGFloat = 360

    init(scrollView: NSScrollView, textView: CodeNSTextView) {
        self.scrollView = scrollView
        self.minimap = MinimapView(textView: textView, scrollView: scrollView)
        super.init(frame: .zero)
        addSubview(scrollView)
        addSubview(minimap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas pris en charge") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let visible = showsMinimap && bounds.width - Self.minimapWidth >= Self.minimumEditorWidth
        let width = visible ? Self.minimapWidth : 0
        scrollView.frame = NSRect(x: 0, y: 0, width: bounds.width - width, height: bounds.height)
        minimap.frame = NSRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
        if minimap.isHidden == visible {
            minimap.isHidden = !visible
            if visible { minimap.setNeedsRebuild() }
        }
    }
}

/// Vue d'ensemble miniature du document : une rangée de quelques points par
/// ligne visible (les lignes repliées sont sautées), colorée comme le texte,
/// avec un cadre pour la partie affichée. Clic : va à cet endroit ;
/// glisser : fait défiler.
@MainActor
final class MinimapView: NSView {
    private weak var textView: CodeNSTextView?
    private weak var scrollView: NSScrollView?

    /// Un morceau de texte non blanc, en colonnes.
    private struct Segment {
        var column: Int
        var length: Int
        var color: NSColor
    }

    /// Une rangée = une ligne affichée de l'éditeur.
    private var rowStarts: [Int] = [0]
    private var rowSegments: [[Segment]] = [[]]
    private var needsRebuild = true
    private var rebuildScheduled = false
    private var dragAnchor: CGFloat?
    private var observers: [any NSObjectProtocol] = []

    static let rowHeight: CGFloat = 2.5
    static let columnWidth: CGFloat = 1.1
    private static let maxColumns = 160
    private static let inset: CGFloat = 6

    init(textView: CodeNSTextView, scrollView: NSScrollView) {
        self.textView = textView
        self.scrollView = scrollView
        super.init(frame: .zero)
        let center = NotificationCenter.default
        if let storage = textView.textStorage {
            observers.append(center.addObserver(
                forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.setNeedsRebuild() }
            })
        }
        scrollView.contentView.postsBoundsChangedNotifications = true
        observers.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        })
        observers.append(center.addObserver(
            forName: NSView.frameDidChangeNotification, object: textView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas pris en charge") }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Le texte ou ses attributs ont changé : reconstruit au prochain tour de boucle
    /// (plusieurs modifications d'affilée ne coûtent qu'une reconstruction).
    func setNeedsRebuild() {
        needsRebuild = true
        guard !rebuildScheduled, !isHidden else { return }
        rebuildScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            rebuildScheduled = false
            needsDisplay = true
        }
    }

    // MARK: - Modèle

    private func rebuildIfNeeded() {
        guard needsRebuild, let storage = textView?.textStorage else { return }
        needsRebuild = false
        let string = storage.string as NSString
        let length = string.length
        var starts = [0]
        var segments: [[Segment]] = [[]]
        starts.reserveCapacity(string.length / 30 + 1)
        segments.reserveCapacity(string.length / 30 + 1)

        var characters = [unichar](repeating: 0, count: length)
        if length > 0 { string.getCharacters(&characters, range: NSRange(location: 0, length: length)) }

        var column = 0
        var current: Segment?
        func flush() {
            if let segment = current { segments[segments.count - 1].append(segment) }
            current = nil
        }

        storage.enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, range, _ in
            if attributes[.codeFolded] != nil { return }  // texte caché par un repli
            let color = attributes[.foregroundColor] as? NSColor ?? .textColor
            for index in range.location ..< NSMaxRange(range) {
                switch characters[index] {
                case 0x0A:  // \n : nouvelle rangée
                    flush()
                    column = 0
                    starts.append(index + 1)
                    segments.append([])
                case 0x0D:
                    flush()
                case 0x09:  // tabulation
                    flush()
                    column = (column / 4 + 1) * 4
                case 0x20:
                    flush()
                    column += 1
                default:
                    if column < Self.maxColumns {
                        if current == nil || current!.color !== color {
                            flush()
                            current = Segment(column: column, length: 0, color: color)
                        }
                        current!.length += 1
                    } else {
                        flush()
                    }
                    column += 1
                }
            }
            flush()  // changement de couleur à la fin d'un morceau d'attributs
        }
        flush()
        rowStarts = starts
        rowSegments = segments
    }

    /// Rangée contenant ce caractère.
    private func row(forCharacter location: Int) -> Int {
        var low = 0
        var high = rowStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if rowStarts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low
    }

    // MARK: - Géométrie

    private struct Geometry {
        /// Décalage vertical du contenu de la minimap (quand il dépasse la hauteur).
        var offset: CGFloat
        /// Cadre de la partie visible, en coordonnées de la minimap.
        var viewport: NSRect
        /// Hauteur totale du document dans l'éditeur, et de la partie visible.
        var documentHeight: CGFloat
        var visibleHeight: CGFloat
    }

    private func geometry() -> Geometry? {
        guard let textView, let scrollView else { return nil }
        let clip = scrollView.contentView.bounds
        let documentHeight = max(textView.frame.height, clip.height)
        let contentHeight = CGFloat(rowStarts.count) * Self.rowHeight + Self.inset * 2

        let scrollable = documentHeight - clip.height
        let fraction = scrollable > 0 ? min(max(clip.minY / scrollable, 0), 1) : 0
        let offset = max(contentHeight - bounds.height, 0) * fraction

        let topIndex = textView.characterIndexForInsertion(at: NSPoint(x: 0, y: clip.minY))
        let bottomIndex = textView.characterIndexForInsertion(at: NSPoint(x: 0, y: clip.maxY - 1))
        let top = row(forCharacter: topIndex)
        let bottom = max(row(forCharacter: bottomIndex), top)
        let viewport = NSRect(
            x: 0,
            y: Self.inset + CGFloat(top) * Self.rowHeight - offset,
            width: bounds.width,
            height: CGFloat(bottom - top + 1) * Self.rowHeight
        )
        return Geometry(offset: offset, viewport: viewport, documentHeight: documentHeight, visibleHeight: clip.height)
    }

    // MARK: - Dessin

    override func draw(_ rect: NSRect) {
        rebuildIfNeeded()
        // La zone à redessiner peut déborder (voire être infinie) : on la borne.
        let dirtyRect = rect.intersection(bounds)
        guard !dirtyRect.isEmpty, let geometry = geometry(), geometry.offset.isFinite else { return }

        NSColor.separatorColor.withAlphaComponent(0.35).setFill()
        NSRect(x: 0, y: dirtyRect.minY, width: 1, height: dirtyRect.height).fill()

        let firstRow = max(Int((dirtyRect.minY + geometry.offset - Self.inset) / Self.rowHeight), 0)
        let lastRow = min(Int((dirtyRect.maxY + geometry.offset - Self.inset) / Self.rowHeight) + 1, rowSegments.count)
        let segmentHeight = max(Self.rowHeight - 0.8, 1)
        if firstRow < lastRow {
            var lastColor: NSColor?
            for row in firstRow ..< lastRow {
                let y = Self.inset + CGFloat(row) * Self.rowHeight - geometry.offset
                for segment in rowSegments[row] {
                    if lastColor !== segment.color {
                        segment.color.withAlphaComponent(0.7).setFill()
                        lastColor = segment.color
                    }
                    NSRect(
                        x: Self.inset + CGFloat(segment.column) * Self.columnWidth,
                        y: y,
                        width: CGFloat(segment.length) * Self.columnWidth,
                        height: segmentHeight
                    ).fill()
                }
            }
        }

        let viewport = geometry.viewport.insetBy(dx: 1, dy: 0)
        NSColor.labelColor.withAlphaComponent(dragAnchor == nil ? 0.08 : 0.14).setFill()
        viewport.fill()
        NSColor.labelColor.withAlphaComponent(0.18).setStroke()
        let border = NSBezierPath(rect: viewport.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }

    // MARK: - Souris

    override func mouseDown(with event: NSEvent) {
        rebuildIfNeeded()
        guard let geometry = geometry() else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !geometry.viewport.contains(point) {
            // Va à l'endroit cliqué, centré.
            let row = min(max(Int((point.y + geometry.offset - Self.inset) / Self.rowHeight), 0), rowStarts.count - 1)
            scrollToRow(row)
        }
        dragAnchor = point.y
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor = dragAnchor, let geometry = geometry(), let scrollView else { return }
        let point = convert(event.locationInWindow, from: nil)
        let delta = point.y - anchor
        dragAnchor = point.y
        // Un point de minimap vaut ce rapport en points de document.
        let contentHeight = CGFloat(rowStarts.count) * Self.rowHeight
        guard contentHeight > 0 else { return }
        let ratio = geometry.documentHeight / contentHeight
        let clip = scrollView.contentView
        let maxY = max(geometry.documentHeight - geometry.visibleHeight, 0)
        let y = min(max(clip.bounds.minY + delta * ratio, 0), maxY)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    override func mouseUp(with event: NSEvent) {
        dragAnchor = nil
        needsDisplay = true
    }

    private func scrollToRow(_ row: Int) {
        guard let textView, let scrollView, let layoutManager = textView.layoutManager else { return }
        let length = (textView.string as NSString).length
        let location = min(rowStarts[row], length)
        let lineRect: NSRect
        if location >= length, !layoutManager.extraLineFragmentRect.isEmpty {
            lineRect = layoutManager.extraLineFragmentRect
        } else if layoutManager.numberOfGlyphs > 0 {
            let glyph = layoutManager.glyphIndexForCharacter(at: min(location, max(length - 1, 0)))
            lineRect = layoutManager.lineFragmentRect(forGlyphAt: min(glyph, layoutManager.numberOfGlyphs - 1),
                                                      effectiveRange: nil)
        } else {
            lineRect = .zero
        }
        let clip = scrollView.contentView
        let lineY = lineRect.midY + textView.textContainerOrigin.y
        let maxY = max(textView.frame.height - clip.bounds.height, 0)
        let y = min(max(lineY - clip.bounds.height / 2, 0), maxY)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(clip)
    }
}
