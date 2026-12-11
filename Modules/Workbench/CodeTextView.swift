import SwiftUI
import AppKit
import Core
import LivePreview

/// Éditeur de code (NSTextView) : numéros de ligne, coloration syntaxique
/// incrémentale (analyseur maison de Core, une quinzaine de langages),
/// indentation automatique, retour à la ligne optionnel, navigation vers une ligne.
struct CodeTextView: NSViewRepresentable {
    let documentID: UUID
    let text: String
    let syntax: SyntaxLanguage
    let fontSize: Double
    let softWrap: Bool
    let revealRequest: LineHighlightRequest?
    let onTextChange: (String) -> Void
    /// (ligne, causé par une frappe)
    let onCursorLine: (Int, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = CodeNSTextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 10)
        textView.insertionPointColor = .controlAccentColor
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textStorage?.delegate = context.coordinator.highlighter

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView

        let ruler = LineNumberRuler(textView: textView, scrollView: scrollView)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        context.coordinator.ruler = ruler

        context.coordinator.textView = textView
        context.coordinator.apply(self, force: true)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(self, force: false)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        weak var textView: CodeNSTextView?
        weak var ruler: LineNumberRuler?
        let highlighter = SyntaxHighlighter()
        private var documentID: UUID?
        private var fontSize: Double?
        private var softWrap: Bool?
        private var lastRevealID: UUID?
        private var isEditing = false
        private var isApplying = false

        init(_ parent: CodeTextView) { self.parent = parent }

        func apply(_ view: CodeTextView, force: Bool) {
            guard let textView else { return }
            isApplying = true
            defer { isApplying = false }

            highlighter.language = view.syntax
            if force || fontSize != view.fontSize {
                fontSize = view.fontSize
                let font = NSFont.monospacedSystemFont(ofSize: view.fontSize, weight: .regular)
                textView.font = font
                highlighter.font = font
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineHeightMultiple = 1.15
                textView.defaultParagraphStyle = paragraph
                textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
                ruler?.font = NSFont.monospacedDigitSystemFont(ofSize: max(9, view.fontSize - 2), weight: .regular)
                highlighter.highlightAll(textView.textStorage)
            }
            if force || softWrap != view.softWrap {
                softWrap = view.softWrap
                configureWrapping(textView, wrap: view.softWrap)
            }
            if force || documentID != view.documentID {
                documentID = view.documentID
                textView.string = view.text
                textView.undoManager?.removeAllActions()
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scroll(.zero)
                ruler?.invalidateLineStarts()
            } else if textView.string != view.text {
                // Modification externe (IA…) : on garde la sélection si possible.
                let selection = textView.selectedRange()
                textView.string = view.text
                textView.setSelectedRange(NSRange(location: min(selection.location, (view.text as NSString).length), length: 0))
                ruler?.invalidateLineStarts()
            }
            // Langage changé sans modification du texte (fichier renommé…).
            if highlighter.needsFullPass { highlighter.highlightAll(textView.textStorage) }
            if let request = view.revealRequest, request.id != lastRevealID {
                lastRevealID = request.id
                reveal(line: request.line, in: textView)
            }
        }

        private func configureWrapping(_ textView: NSTextView, wrap: Bool) {
            guard let container = textView.textContainer, let scrollView = textView.enclosingScrollView else { return }
            if wrap {
                container.widthTracksTextView = true
                container.containerSize = NSSize(width: scrollView.contentSize.width, height: .greatestFiniteMagnitude)
                textView.isHorizontallyResizable = false
                textView.frame.size.width = scrollView.contentSize.width
                scrollView.hasHorizontalScroller = false
            } else {
                container.widthTracksTextView = false
                container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
                textView.isHorizontallyResizable = true
                textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
                scrollView.hasHorizontalScroller = true
            }
        }

        private func reveal(line: Int, in textView: NSTextView) {
            let text = textView.string as NSString
            var location = 0
            var current = 1
            while current < line, location < text.length {
                let range = text.lineRange(for: NSRange(location: location, length: 0))
                location = NSMaxRange(range)
                current += 1
            }
            let lineRange = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: lineRange.location, length: 0))
            textView.scrollRangeToVisible(lineRange)
            var trimmed = lineRange
            if trimmed.length > 0, text.character(at: NSMaxRange(trimmed) - 1) == 10 { trimmed.length -= 1 }
            if trimmed.length > 0 { textView.showFindIndicator(for: trimmed) }
        }

        // MARK: NSTextViewDelegate

        func textDidChange(_ notification: Notification) {
            guard let textView, !isApplying else { return }
            isEditing = true
            ruler?.invalidateLineStarts()
            parent.onTextChange(textView.string)
            DispatchQueue.main.async { [weak self] in self?.isEditing = false }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView, !isApplying else { return }
            let line = ruler?.lineNumber(at: textView.selectedRange().location) ?? 1
            ruler?.currentLine = line
            parent.onCursorLine(line, isEditing)
        }
    }
}

/// NSTextView avec indentation adaptée au code (4 espaces, reprise de l'indentation).
final class CodeNSTextView: NSTextView {
    override func insertTab(_ sender: Any?) {
        insertText("    ", replacementRange: selectedRange())
    }

    override func insertNewline(_ sender: Any?) {
        let text = string as NSString
        let location = selectedRange().location
        let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
        let before = text.substring(with: NSRange(location: lineRange.location, length: location - lineRange.location))
        var indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix(":") || trimmed.hasSuffix("{") || trimmed.hasSuffix("(") || trimmed.hasSuffix("[") {
            indent += "    "
        }
        insertText("\n" + indent, replacementRange: selectedRange())
    }
}

/// Règle verticale affichant les numéros de ligne.
final class LineNumberRuler: NSRulerView {
    var font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular) { didSet { needsDisplay = true } }
    var currentLine = 1 { didSet { if oldValue != currentLine { needsDisplay = true } } }
    private weak var textView: NSTextView?
    private var lineStarts: [Int] = [0]
    private var lineStartsValid = false

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 44
        NotificationCenter.default.addObserver(
            self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        scrollView.contentView.postsBoundsChangedNotifications = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) indisponible") }

    @objc private func boundsChanged() { needsDisplay = true }

    func invalidateLineStarts() {
        lineStartsValid = false
        needsDisplay = true
    }

    private func ensureLineStarts() {
        guard !lineStartsValid, let text = textView?.string as NSString? else { return }
        var starts = [0]
        starts.reserveCapacity(text.length / 30 + 1)
        let length = text.length
        var index = 0
        while index < length {
            if text.character(at: index) == 10 { starts.append(index + 1) }
            index += 1
        }
        lineStarts = starts
        lineStartsValid = true
        let digits = max(2, String(starts.count).count)
        let needed = CGFloat(digits) * font.maximumAdvancement.width + 22
        if abs(needed - ruleThickness) > 1 { ruleThickness = needed }
    }

    /// Numéro de ligne (1…) d'une position de caractère.
    func lineNumber(at location: Int) -> Int {
        ensureLineStarts()
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low + 1
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        ensureLineStarts()
        let visible = textView.visibleRect
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let origin = textView.textContainerOrigin
        let length = (textView.string as NSString).length

        func draw(_ number: Int, y: CGFloat, height: CGFloat) {
            let isCurrent = number == currentLine
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: isCurrent ? NSColor.labelColor : NSColor.tertiaryLabelColor,
            ]
            let label = NSAttributedString(string: "\(number)", attributes: attributes)
            let size = label.size()
            let point = convert(NSPoint(x: 0, y: y + origin.y), from: textView)
            label.draw(at: NSPoint(x: ruleThickness - size.width - 10, y: point.y + (height - size.height) / 2))
        }

        var lineIndex = lineNumber(at: charRange.location) - 1
        while lineIndex < lineStarts.count {
            let start = lineStarts[lineIndex]
            if start > NSMaxRange(charRange) || start > length { break }
            if start == length {
                // Dernière ligne vide (après un retour à la ligne final).
                let extra = layoutManager.extraLineFragmentRect
                if extra.height > 0 { draw(lineIndex + 1, y: extra.minY, height: extra.height) }
                break
            }
            let glyph = layoutManager.glyphIndexForCharacter(at: start)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            draw(lineIndex + 1, y: fragment.minY, height: fragment.height)
            lineIndex += 1
        }
    }
}
