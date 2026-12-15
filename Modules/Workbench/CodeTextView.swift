import SwiftUI
import AppKit
import Execution
import Core
import LivePreview
import AIEngine
import GitKit
import LanguageServer

/// Éditeur de code (NSTextView) : numéros de ligne, coloration syntaxique
/// incrémentale (analyseur maison de Core, une quinzaine de langages),
/// repli de code, multi-curseurs, minimap, indentation automatique, retour à la ligne optionnel,
/// navigation vers une ligne.
struct CodeTextView: NSViewRepresentable {
    let documentID: UUID
    let text: String
    let syntax: SyntaxLanguage
    let fontSize: Double
    let softWrap: Bool
    /// Accolades colorées selon leur niveau.
    var bracketColors: Bool = true
    let showsMinimap: Bool
    let revealRequest: LineHighlightRequest?
    /// Valeurs Python en bout de ligne (vide = rien à afficher).
    var inlineValues: [InlineValue] = []
    /// `true` si le code a changé depuis l'exécution : valeurs atténuées.
    var inlineValuesDimmed = false
    /// Contenu du fichier au dernier commit (nil = pas de dépôt Git) : marques dans la marge.
    var gitBase: String? = nil
    /// Erreurs et avertissements du serveur de langage, soulignés dans le texte.
    var diagnostics: [LSPDiagnostic] = []
    /// Points d'arrêt du débogueur (lignes à partir de 1), pastilles rouges dans la marge.
    var breakpoints: Set<Int> = []
    /// Ligne où le débogueur est en pause (surlignée en jaune).
    var debugLine: Int? = nil
    /// Clic dans la marge des numéros : pose ou enlève un point d'arrêt. nil = désactivé.
    var onToggleBreakpoint: ((Int) -> Void)?
    /// « Aller à la définition » (⌘-clic, menu) : ligne et colonne UTF-16, à partir de 0.
    /// nil = aucun serveur de langage pour ce fichier.
    var onGoToDefinition: ((Int, Int) -> Void)?
    /// Survol d'un symbole : ligne et colonne → texte d'aide du serveur de langage (nil = rien).
    var onHover: (@MainActor (Int, Int) async -> String?)?
    /// « Renommer le symbole… » : ligne, colonne et nouveau nom. nil = aucun serveur de langage.
    var onRename: ((Int, Int, String) -> Void)?
    /// ruff : texte mis en forme ou corrigé (nil = échec). nil = fichier non Python ou ruff absent.
    var onRuff: (@MainActor (RuffTool.Action, String) async -> String?)?
    /// Barre « Rechercher / Remplacer » de ce volet (⌘F).
    var findController: FindController?
    let onTextChange: (String) -> Void
    /// Position gardée de ce document (sélection, défilement), remise quand on l'ouvre.
    var restoredViewState: EditorViewState? = nil
    /// Nouvelle position du document affiché (déplacement du curseur, défilement).
    var onViewState: ((UUID, EditorViewState) -> Void)?
    /// (ligne, causé par une frappe)
    let onCursorLine: (Int, Bool) -> Void
    /// Menu clic droit « IA » : tâche demandée et lignes sélectionnées (nil = tout le fichier).
    var onAIAction: ((AITask, ClosedRange<Int>?) -> Void)?
    /// Autocomplétion inline : (texte avant le curseur, texte après) → suite de la ligne.
    /// nil = désactivée.
    var onRequestCompletion: (@MainActor (String, String) async -> String?)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> EditorContainerView {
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
        context.coordinator.highlighter.onRepaint = { [weak textView] in textView?.scheduleBracketUpdate() }
        textView.layoutManager?.delegate = textView.foldingDelegate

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
        context.coordinator.observeScrolling(of: scrollView)

        let container = EditorContainerView(scrollView: scrollView, textView: textView)
        container.showsMinimap = showsMinimap

        context.coordinator.textView = textView
        textView.findController = findController
        findController?.textView = textView
        textView.onCommandClick = { [weak coordinator = context.coordinator] index in
            coordinator?.goToDefinition(at: index) ?? false
        }
        textView.onSymbolHover = { [weak coordinator = context.coordinator] index in
            await coordinator?.hoverText(at: index)
        }
        textView.onRuffRequest = context.coordinator.ruffRequest()
        context.coordinator.apply(self, force: true)
        return container
    }

    func updateNSView(_ container: EditorContainerView, context: Context) {
        container.showsMinimap = showsMinimap
        context.coordinator.parent = self
        if let textView = context.coordinator.textView, (textView.onRuffRequest == nil) != (onRuff == nil) {
            textView.onRuffRequest = context.coordinator.ruffRequest()
        }
        if let textView = context.coordinator.textView, textView.findController !== findController {
            textView.findController = findController
            findController?.textView = textView
        }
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
        private var completionTask: Task<Void, Never>?
        /// Augmente à chaque modification : une suggestion arrivée trop tard est ignorée.
        private var editCount = 0
        private var gitTask: Task<Void, Never>?
        private var lastGitBase: String?
        private var lastGitDocument: UUID?
        /// Défilement à remettre une fois la mise en page faite (annulé par une navigation).
        private var pendingScroll: Task<Void, Never>?
        nonisolated(unsafe) private var scrollObserver: (any NSObjectProtocol)?

        init(_ parent: CodeTextView) { self.parent = parent }

        deinit {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }

        /// Chaque défilement de l'utilisateur est retenu pour le document affiché.
        func observeScrolling(of scrollView: NSScrollView) {
            scrollView.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportViewState() }
            }
        }

        /// Envoie la position actuelle (sélection, ligne, défilement) du document affiché.
        private func reportViewState() {
            guard let textView, let documentID, !isApplying, pendingScroll == nil,
                  let onViewState = parent.onViewState else { return }
            let selection = textView.selectedRange()
            let state = EditorViewState(
                selectionLocation: selection.location,
                selectionLength: selection.length,
                line: ruler?.lineNumber(at: selection.location) ?? 1,
                scrollY: Double(textView.enclosingScrollView?.contentView.bounds.origin.y ?? 0)
            )
            onViewState(documentID, state)
        }

        /// Remet la sélection tout de suite, et le défilement après la mise en page du texte.
        private func restore(_ state: EditorViewState?, in textView: NSTextView) {
            pendingScroll?.cancel()
            pendingScroll = nil
            let length = (textView.string as NSString).length
            guard let state else {
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scroll(.zero)
                ruler?.currentLine = 1
                return
            }
            let location = min(max(0, state.selectionLocation), length)
            let selection = NSRange(location: location, length: min(max(0, state.selectionLength), length - location))
            textView.setSelectedRange(selection)
            ruler?.currentLine = ruler?.lineNumber(at: location) ?? 1
            textView.scroll(.zero)
            guard state.scrollY > 0 else { return }
            pendingScroll = Task { @MainActor [weak self, weak textView] in
                await Task.yield()
                defer { self?.pendingScroll = nil }
                guard !Task.isCancelled, let textView, let scrollView = textView.enclosingScrollView,
                      let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
                let visible = scrollView.contentView.bounds.height
                layoutManager.ensureLayout(forBoundingRect: NSRect(
                    x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: state.scrollY + visible
                ), in: container)
                let maxY = max(0, textView.frame.height - visible)
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(state.scrollY, maxY)))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }

        /// Recalcule les marques Git (ajouté / modifié / supprimé) de la marge.
        func scheduleGitMarks(delay: Duration) {
            gitTask?.cancel()
            guard let base = parent.gitBase, let textView else {
                ruler?.gitChanges = LineChanges()
                return
            }
            let current = textView.string
            gitTask = Task { @MainActor [weak self] in
                if delay > .zero {
                    try? await Task.sleep(for: delay)
                    if Task.isCancelled { return }
                }
                let changes = await Task.detached(priority: .utility) {
                    LineChanges.compute(base: base, current: current)
                }.value
                if Task.isCancelled { return }
                self?.ruler?.gitChanges = changes
            }
        }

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
            if textView.colorsBrackets != view.bracketColors {
                textView.colorsBrackets = view.bracketColors
                textView.scheduleBracketUpdate()
            }
            var textChanged = false
            defer { if textChanged { textView.findController?.textDidChange() } }
            if force || documentID != view.documentID {
                documentID = view.documentID
                textChanged = true
                textView.string = view.text
                textView.undoManager?.removeAllActions()
                textView.invalidateFoldRegions()
                ruler?.invalidateLineStarts()
                restore(view.restoredViewState, in: textView)
            } else if textView.string != view.text {
                // Modification externe (IA…) : seule la partie changée est remplacée,
                // comme une frappe, pour que ⌘Z l'annule.
                textChanged = true
                replaceChangedRange(of: textView, with: view.text)
                textView.invalidateFoldRegions()
                ruler?.invalidateLineStarts()
            }
            // Langage changé sans modification du texte (fichier renommé…).
            if highlighter.needsFullPass { highlighter.highlightAll(textView.textStorage) }
            textView.setInlineValues(view.inlineValues, dimmed: view.inlineValuesDimmed)
            textView.setDiagnostics(view.diagnostics)
            if ruler?.breakpoints != view.breakpoints { ruler?.breakpoints = view.breakpoints }
            ruler?.onToggleBreakpoint = view.onToggleBreakpoint
            if textView.debugLine != view.debugLine { textView.debugLine = view.debugLine }
            if force || view.gitBase != lastGitBase || view.documentID != lastGitDocument {
                lastGitBase = view.gitBase
                lastGitDocument = view.documentID
                scheduleGitMarks(delay: .zero)
            }
            if view.onRequestCompletion == nil {
                completionTask?.cancel()
                textView.clearGhost()
            }
            if let request = view.revealRequest, request.id != lastRevealID {
                lastRevealID = request.id
                reveal(line: request.line, in: textView)
            }
        }

        private func replaceChangedRange(of textView: NSTextView, with text: String) {
            let old = textView.string as NSString
            let new = text as NSString
            var prefix = 0
            let shortest = min(old.length, new.length)
            while prefix < shortest, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
            var suffix = 0
            while suffix < shortest - prefix,
                  old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
            // Ne pas couper une paire UTF-16 (émoji…) : les deux bords sont communs aux deux textes.
            if prefix > 0, CFStringIsSurrogateHighCharacter(old.character(at: prefix - 1)) { prefix -= 1 }
            if suffix > 0, CFStringIsSurrogateLowCharacter(old.character(at: old.length - suffix)) { suffix -= 1 }
            let range = NSRange(location: prefix, length: old.length - prefix - suffix)
            let replacement = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix))
            let selection = textView.selectedRange()
            if textView.shouldChangeText(in: range, replacementString: replacement) {
                textView.textStorage?.replaceCharacters(in: range, with: replacement)
                textView.didChangeText()
            } else {
                textView.string = text
            }
            let length = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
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
            pendingScroll?.cancel()
            pendingScroll = nil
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
            textView.invalidateFoldRegions()
            ruler?.invalidateLineStarts()
            parent.onTextChange(textView.string)
            textView.findController?.textDidChange()
            DispatchQueue.main.async { [weak self] in self?.isEditing = false }
            editCount += 1
            scheduleCompletion()
            scheduleGitMarks(delay: .milliseconds(300))
        }

        // MARK: Autocomplétion inline

        /// Demande une suggestion après une courte pause de frappe, si le curseur
        /// est seul, en fin de ligne, après du texte.
        private func scheduleCompletion() {
            completionTask?.cancel()
            guard let request = parent.onRequestCompletion, let textView,
                  !textView.hasMultipleCarets, !textView.hasMarkedText() else { return }
            let selection = textView.selectedRange()
            guard selection.length == 0 else { return }
            let text = textView.string as NSString
            var lineStart = 0
            var contentsEnd = 0
            text.getLineStart(&lineStart, end: nil, contentsEnd: &contentsEnd, for: selection)
            let rest = text.substring(with: NSRange(location: selection.location, length: contentsEnd - selection.location))
            let line = text.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
            guard rest.allSatisfy(\.isWhitespace),
                  !line.trimmingCharacters(in: .whitespaces).isEmpty else { return }

            let edit = editCount
            completionTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let self, let textView = self.textView,
                      textView.ghostText == nil, self.editCount == edit else { return }
                // Contexte limité autour du curseur (gros fichiers).
                let full = textView.string as NSString
                let beforeStart = max(0, selection.location - 6000)
                let before = full.substring(with: NSRange(location: beforeStart, length: selection.location - beforeStart))
                let after = full.substring(with: NSRange(location: selection.location,
                                                         length: min(1500, full.length - selection.location)))
                guard let suggestion = await request(before, after), !Task.isCancelled,
                      self.editCount == edit, textView.selectedRange() == selection,
                      textView.window?.firstResponder === textView else { return }
                textView.showGhost(suggestion, at: selection.location)
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView, !isApplying, !textView.isManagingCarets else { return }
            let line = ruler?.lineNumber(at: textView.selectedRange().location) ?? 1
            ruler?.currentLine = line
            parent.onCursorLine(line, isEditing)
            reportViewState()
        }

        // MARK: Menu clic droit « IA »

        /// Actions IA proposées en tête du menu contextuel, dans cet ordre.
        static let aiMenuTasks: [(task: AITask, key: String, symbol: String)] = [
            (.explain, "ai.menu.explain", "questionmark.bubble"),
            (.fixError, "ai.menu.fix", "wrench.and.screwdriver"),
            (.improve, "ai.menu.improve", "wand.and.stars"),
            (.comment, "ai.menu.comment", "text.bubble"),
            (.writeTests, "ai.menu.tests", "checkmark.seal"),
        ]

        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            var index = 0
            if parent.onAIAction != nil {
                let submenu = NSMenu(title: L("ai.menu.title"))
                for entry in Self.aiMenuTasks {
                    let item = NSMenuItem(title: L(dynamic: entry.key), action: #selector(runAIAction(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = entry.task.rawValue
                    item.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)
                    submenu.addItem(item)
                }
                let root = NSMenuItem(title: L("ai.menu.title"), action: nil, keyEquivalent: "")
                root.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
                root.submenu = submenu
                menu.insertItem(root, at: index)
                index += 1
            }
            if parent.onGoToDefinition != nil, charIndex != NSNotFound {
                let item = NSMenuItem(title: L("editor.goToDefinition"), action: #selector(goToDefinitionFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = charIndex
                item.image = NSImage(systemSymbolName: "arrow.forward.to.line", accessibilityDescription: nil)
                menu.insertItem(item, at: index)
                index += 1
            }
            if parent.onRename != nil, charIndex != NSNotFound, textView?.identifierRange(at: charIndex) != nil {
                let item = NSMenuItem(title: L("editor.renameSymbol"), action: #selector(renameFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = charIndex
                item.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
                menu.insertItem(item, at: index)
                index += 1
            }
            if parent.onRuff != nil, let textView, textView.isEditable {
                for (key, action, symbol) in [("editor.formatDocument", #selector(CodeNSTextView.formatDocument(_:)), "text.alignleft"),
                                              ("editor.fixProblems", #selector(CodeNSTextView.fixLintProblems(_:)), "wand.and.stars")] {
                    let item = NSMenuItem(title: L(dynamic: key), action: action, keyEquivalent: "")
                    item.target = textView
                    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                    menu.insertItem(item, at: index)
                    index += 1
                }
            }
            if index > 0 { menu.insertItem(.separator(), at: index) }
            return menu
        }

        /// Ligne et colonne UTF-16 (à partir de 0) de ce caractère.
        func position(of index: Int) -> (line: Int, character: Int)? {
            guard let textView, let ruler else { return nil }
            let text = textView.string as NSString
            let location = min(max(0, index), text.length)
            let line = ruler.lineNumber(at: location) - 1
            let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
            return (line, location - lineStart)
        }

        /// Relais vers `parent.onRuff` (toujours le dernier), nil si ruff n'est pas proposé.
        func ruffRequest() -> (@MainActor (RuffTool.Action, String) async -> String?)? {
            guard parent.onRuff != nil else { return nil }
            return { [weak self] (action: RuffTool.Action, text: String) async -> String? in
                guard let handler = self?.parent.onRuff else { return nil }
                return await handler(action, text)
            }
        }

        func hoverText(at index: Int) async -> String? {
            guard let handler = parent.onHover, let position = position(of: index) else { return nil }
            return await handler(position.line, position.character)
        }

        @objc private func renameFromMenu(_ sender: NSMenuItem) {
            guard let index = sender.representedObject as? Int else { return }
            askRename(at: index)
        }

        /// Demande le nouveau nom (feuille sur la fenêtre, mot actuel prérempli) puis renomme.
        func askRename(at index: Int) {
            guard parent.onRename != nil, let textView, let word = textView.identifierRange(at: index),
                  let position = position(of: word.location) else { NSSound.beep(); return }
            let current = (textView.string as NSString).substring(with: word)
            let alert = NSAlert()
            alert.messageText = L("editor.rename.title")
            alert.informativeText = L("editor.rename.message")
            let field = NSTextField(string: current)
            field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
            field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            alert.accessoryView = field
            alert.addButton(withTitle: L("editor.rename.confirm"))
            alert.addButton(withTitle: L("common.cancel"))
            alert.window.initialFirstResponder = field
            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard response == .alertFirstButtonReturn, !name.isEmpty, name != current else { return }
                self?.parent.onRename?(position.line, position.character, name)
            }
            if let window = textView.window {
                alert.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(alert.runModal())
            }
        }

        @objc private func goToDefinitionFromMenu(_ sender: NSMenuItem) {
            guard let index = sender.representedObject as? Int else { return }
            _ = goToDefinition(at: index)
        }

        /// Demande la définition du symbole à ce caractère. Faux si aucun serveur ne suit le fichier.
        func goToDefinition(at index: Int) -> Bool {
            guard let handler = parent.onGoToDefinition, let position = position(of: index) else { return false }
            handler(position.line, position.character)
            return true
        }

        @objc private func runAIAction(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let task = AITask(rawValue: raw) else { return }
            parent.onAIAction?(task, selectedLines())
        }

        /// Lignes couvertes par la sélection (nil si rien n'est sélectionné).
        func selectedLines() -> ClosedRange<Int>? {
            guard let textView, let ruler else { return nil }
            let range = textView.selectedRange()
            guard range.length > 0 else { return nil }
            let first = ruler.lineNumber(at: range.location)
            let last = ruler.lineNumber(at: max(range.location, NSMaxRange(range) - 1))
            return first...max(first, last)
        }
    }
}

/// NSTextView avec indentation adaptée au code (4 espaces, reprise de l'indentation)
/// repli de code (voir CodeFolding.swift) et multi-curseurs (voir MultiCursor.swift).
final class CodeNSTextView: NSTextView {
    let foldingDelegate = FoldingLayoutDelegate()
    var foldRegionCache: [FoldRegion]?
    var foldRegionsByLine: [Int: FoldRegion] = [:]

    /// Curseurs multiples (vide = un seul curseur, la sélection de la vue).
    var carets: [Caret] = []
    var primaryCaret = 0
    /// Vrai pendant que nous posons nous-mêmes la sélection (les curseurs restent).
    var isManagingCarets = false
    var inlineValuesByLine: [Int: InlineValue] = [:]
    var inlineValuesDimmed = false
    var isMultiEditing = false
    /// Suggestion d'autocomplétion affichée en gris (voir GhostText.swift).
    var ghostText: String?
    var ghostLocation = 0
    /// Erreurs du serveur de langage (voir DiagnosticsDrawing.swift).
    var diagnostics: [LSPDiagnostic] = []
    /// Ligne (1…) où le débogueur est en pause : fond jaune sur toute la largeur.
    var debugLine: Int? { didSet { if oldValue != debugLine { setNeedsDisplay(visibleRect) } } }
    /// ⌘-clic sur un caractère : vrai si le clic a été pris en charge (aller à la définition).
    var onCommandClick: ((Int) -> Bool)?
    private var hoverArea: NSTrackingArea?
    /// Survol d'un symbole (voir SymbolHover.swift) : caractère → texte d'aide.
    var onSymbolHover: (@MainActor (Int) async -> String?)?
    /// ruff (voir CodeFormatting.swift) : action et texte → nouveau texte, nil = échec.
    var onRuffRequest: (@MainActor (RuffTool.Action, String) async -> String?)?
    var symbolHoverTask: Task<Void, Never>?
    var symbolHoverWord: NSRange?
    var symbolHoverPopover: NSPopover?
    /// Correspondances de la recherche (⌘F) surlignées, triées.
    var findMatches: [NSRange] = []
    var currentFindMatch: NSRange?
    weak var findController: FindController?
    /// Accolades du texte (voir BracketHighlighting.swift).
    var brackets: [Bracket] = []
    /// Positions de la paire encadrée sous le curseur (vide = aucune).
    var bracketMatch: [Int] = []
    var colorsBrackets = true
    var bracketUpdatePending = false

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) else { return false }
        unfoldRuns(affectedBy: affectedCharRange)
        shiftCarets(for: affectedCharRange, replacement: replacementString)
        return true
    }

    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        guard super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings) else { return false }
        for value in affectedRanges { unfoldRuns(affectedBy: value.rangeValue) }
        return true
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        if ghostText != nil, ranges.count != 1 || ranges.first?.rangeValue != NSRange(location: ghostLocation, length: 0) {
            clearGhost()
        }
        if !isManagingCarets, !carets.isEmpty {
            carets = []
            setNeedsDisplay(visibleRect)
        }
        let adjusted = textStorage == nil ? ranges : adjustedForFolds(ranges, previous: selectedRange())
        super.setSelectedRanges(adjusted, affinity: affinity, stillSelecting: stillSelecting)
        if !stillSelecting, textStorage != nil { unfoldPartiallySelectedRuns() }
        if textStorage != nil { updateBracketMatch() }
    }

    override func draw(_ dirtyRect: NSRect) {
        drawDebugLine(in: dirtyRect)
        drawExtraSelections(in: dirtyRect)
        drawFindMatches(in: dirtyRect)
        drawBracketMatch(in: dirtyRect)
        super.draw(dirtyRect)
        drawDiagnostics(in: dirtyRect)
        drawInlineValues(in: dirtyRect)
        drawGhostText(in: dirtyRect)
        drawFoldPills(in: dirtyRect)
        drawExtraCarets(in: dirtyRect)
    }

    /// Fond jaune de la ligne où le débogueur est en pause.
    private func drawDebugLine(in dirtyRect: NSRect) {
        guard let debugLine, let layoutManager, let textContainer,
              let ruler = enclosingScrollView?.verticalRulerView as? LineNumberRuler,
              let start = ruler.lineStart(debugLine - 1) else { return }
        let text = string as NSString
        guard start <= text.length else { return }
        let lineRange = text.lineRange(for: NSRange(location: start, length: 0))
        let glyphs = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
        var rect: NSRect
        if glyphs.length == 0 {
            rect = layoutManager.extraLineFragmentRect
            guard rect.height > 0 else { return }
        } else {
            rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        }
        rect.origin.y += textContainerOrigin.y
        rect.origin.x = 0
        rect.size.width = bounds.width
        guard rect.intersects(dirtyRect) else { return }
        NSColor.systemYellow.withAlphaComponent(0.25).setFill()
        rect.fill(using: .sourceOver)
        NSColor.systemYellow.withAlphaComponent(0.8).setFill()
        NSRect(x: 0, y: rect.minY, width: 2, height: rect.height).fill()
    }

    override func mouseDown(with event: NSEvent) {
        clearGhost()
        let point = convert(event.locationInWindow, from: nil)
        if let pill = foldPills(in: visibleRect).first(where: { $0.rect.contains(point) }) {
            unfold(run: pill.run)
            return
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers == .option, event.clickCount == 1 {
            window?.makeFirstResponder(self)
            toggleCaret(at: characterIndexForInsertion(at: point))
            return
        }
        if modifiers == .command, event.clickCount == 1, let onCommandClick,
           let index = characterIndex(under: point) {
            window?.makeFirstResponder(self)
            setSelectedRange(NSRange(location: index, length: 0))
            if onCommandClick(index) { return }
        }
        super.mouseDown(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        updateSymbolHover(at: point)
        guard !diagnostics.isEmpty || toolTip != nil else { return }
        updateDiagnosticToolTip(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        dismissSymbolHover()
    }

    override func keyDown(with event: NSEvent) {
        dismissSymbolHover()
        super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        dismissSymbolHover()
        super.scrollWheel(with: event)
    }

    override func doCommand(by selector: Selector) {
        if hasMultipleCarets, !isManagingCarets, handleMultiCaretCommand(selector) { return }
        super.doCommand(by: selector)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard hasMultipleCarets, !isManagingCarets else {
            let typed = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
            let remainder = ghostRemainder(afterTyping: typed)
            clearGhost()
            super.insertText(string, replacementRange: replacementRange)
            // Le caractère tapé suit la suggestion : le reste reste affiché.
            if let remainder { showGhost(remainder, at: selectedRange().location) }
            return
        }
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        var primaryRange: NSRange?
        if replacementRange.location != NSNotFound {
            primaryRange = replacementRange
        } else if hasMarkedText() {
            primaryRange = markedRange()
        }
        managingCarets { unmarkText() }
        insertAtCarets(text, primaryRange: primaryRange)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard hasMultipleCarets, !isManagingCarets else {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            return
        }
        managingCarets { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
        if primaryCaret < carets.count { carets[primaryCaret] = Caret(range: self.selectedRange()) }
    }

    override func copy(_ sender: Any?) {
        if !copyCarets() { super.copy(sender) }
    }

    override func cut(_ sender: Any?) {
        if !cutCarets() { super.cut(sender) }
    }

    override func paste(_ sender: Any?) {
        if !pasteCarets() { super.paste(sender) }
    }

    override func insertTab(_ sender: Any?) {
        if acceptGhost() { return }
        insertText("    ", replacementRange: selectedRange())
    }

    /// Échap efface d'abord la suggestion de l'IA.
    override func cancelOperation(_ sender: Any?) {
        if ghostText != nil {
            clearGhost()
            return
        }
        if let findController, findController.isVisible {
            findController.hide()
            return
        }
        super.cancelOperation(sender)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, let findController { FindController.current = findController }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        clearGhost()
        return super.resignFirstResponder()
    }

    override func insertNewline(_ sender: Any?) {
        if hasMultipleCarets, !isManagingCarets {
            insertNewlineAtCarets()
            return
        }
        insertText(newlineText(at: selectedRange().location), replacementRange: selectedRange())
    }
}

/// Règle verticale affichant les numéros de ligne.
final class LineNumberRuler: NSRulerView {
    var font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular) { didSet { needsDisplay = true } }
    var currentLine = 1 { didSet { if oldValue != currentLine { needsDisplay = true } } }
    private weak var textView: NSTextView?
    private var lineStarts: [Int] = [0]
    private var lineStartsValid = false
    /// Colonne des chevrons de repli, à droite des numéros.
    private let foldColumn: CGFloat = 14
    /// Les chevrons ▾ (dépliés) ne s'affichent qu'au survol de la marge.
    private var isHovering = false { didSet { if oldValue != isHovering { needsDisplay = true } } }
    /// Différences avec le dernier commit, dessinées en barre fine à gauche des numéros.
    var gitChanges = LineChanges() {
        didSet { if oldValue != gitChanges { gitMarks = nil; needsDisplay = true } }
    }
    private var gitMarks: [LineChanges.Mark]?
    private var gitDeleted: Set<Int> = []
    /// Points d'arrêt (lignes à partir de 1) : pastille rouge derrière le numéro.
    var breakpoints: Set<Int> = [] { didSet { if oldValue != breakpoints { needsDisplay = true } } }
    /// Clic sur un numéro de ligne (1…) : pose ou enlève un point d'arrêt.
    var onToggleBreakpoint: ((Int) -> Void)?

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 52
        NotificationCenter.default.addObserver(
            self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        scrollView.contentView.postsBoundsChangedNotifications = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) indisponible") }

    @objc private func boundsChanged() { needsDisplay = true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    /// Clic sur un chevron : replie ou déplie la zone qui commence à cette ligne.
    /// Clic sur un numéro : pose ou enlève un point d'arrêt.
    override func mouseDown(with event: NSEvent) {
        guard let textView = textView as? CodeNSTextView, let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return super.mouseDown(with: event) }
        let local = convert(event.locationInWindow, from: nil)
        let onChevron = local.x >= ruleThickness - foldColumn - 6
        guard onChevron || onToggleBreakpoint != nil else { return super.mouseDown(with: event) }
        let point = textView.convert(local, from: self)
        let y = point.y - textView.textContainerOrigin.y
        let length = (textView.string as NSString).length
        let extra = layoutManager.extraLineFragmentRect
        if length == 0 || (extra.height > 0 && y >= extra.minY && y < extra.maxY) {
            // Dernière ligne vide : pas de repli possible, mais un point d'arrêt oui.
            if !onChevron { onToggleBreakpoint?(lineNumber(at: length)) }
            return
        }
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: 0, y: y), in: container)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard y >= fragment.minY, y < fragment.maxY else { return }
        let line = lineNumber(at: layoutManager.characterIndexForGlyph(at: glyph)) - 1
        if onChevron {
            if let region = textView.foldRegion(headerLine: line) { textView.toggleFold(region) }
        } else {
            onToggleBreakpoint?(line + 1)
        }
    }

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
        gitMarks = nil
        let digits = max(2, String(starts.count).count)
        let needed = CGFloat(digits) * font.maximumAdvancement.width + 16 + foldColumn
        if abs(needed - ruleThickness) > 1 { ruleThickness = needed }
    }

    /// Début (caractère) de la ligne donnée, comptée à partir de 0. nil au-delà de la fin.
    func lineStart(_ line: Int) -> Int? {
        ensureLineStarts()
        guard line >= 0, line < lineStarts.count else { return nil }
        return lineStarts[line]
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
        let codeView = textView as? CodeNSTextView
        let storage = textView.textStorage

        func drawChevron(folded: Bool, y: CGFloat, height: CGFloat) {
            let name = folded ? "chevron.right" : "chevron.down"
            let config = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold)
                .applying(.init(hierarchicalColor: folded ? .controlAccentColor : .secondaryLabelColor))
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
            let point = convert(NSPoint(x: 0, y: y + origin.y), from: textView)
            let size = image.size
            let x = ruleThickness - foldColumn + (foldColumn - size.width) / 2 - 2
            image.draw(in: NSRect(x: x, y: point.y + (height - size.height) / 2, width: size.width, height: size.height))
        }

        func draw(_ number: Int, y: CGFloat, height: CGFloat) {
            let isCurrent = number == currentLine
            let hasBreakpoint = breakpoints.contains(number)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: hasBreakpoint ? NSColor.white
                    : isCurrent ? NSColor.labelColor : NSColor.tertiaryLabelColor,
            ]
            let label = NSAttributedString(string: "\(number)", attributes: attributes)
            let size = label.size()
            let point = convert(NSPoint(x: 0, y: y + origin.y), from: textView)
            if hasBreakpoint {
                let pillHeight = min(height - 2, size.height + 4)
                let pill = NSRect(x: 7, y: point.y + (height - pillHeight) / 2,
                                  width: ruleThickness - foldColumn - 8, height: pillHeight)
                NSColor.systemRed.withAlphaComponent(0.9).setFill()
                NSBezierPath(roundedRect: pill, xRadius: pillHeight / 2.5, yRadius: pillHeight / 2.5).fill()
            }
            label.draw(at: NSPoint(x: ruleThickness - foldColumn - size.width - 4, y: point.y + (height - size.height) / 2))
        }

        if gitMarks == nil {
            gitMarks = gitChanges.isEmpty ? [] : gitChanges.marks(lineCount: lineStarts.count)
            gitDeleted = Set(gitChanges.deleted)
        }
        let marks = gitMarks ?? []
        func drawGit(line: Int, y: CGFloat, height: CGFloat) {
            guard !marks.isEmpty || !gitDeleted.isEmpty else { return }
            let point = convert(NSPoint(x: 0, y: y + origin.y), from: textView)
            if line < marks.count, marks[line] != .none {
                (marks[line] == .added ? NSColor.systemGreen : NSColor.systemBlue).withAlphaComponent(0.85).setFill()
                NSBezierPath(roundedRect: NSRect(x: 1, y: point.y, width: 3, height: height), xRadius: 1, yRadius: 1).fill()
            }
            if gitDeleted.contains(line) {
                // Petit triangle rouge à la limite haute de la ligne : du texte a été supprimé ici.
                NSColor.systemRed.withAlphaComponent(0.9).setFill()
                let top = point.y
                let path = NSBezierPath()
                path.move(to: NSPoint(x: 0, y: top - 4))
                path.line(to: NSPoint(x: 6, y: top))
                path.line(to: NSPoint(x: 0, y: top + 4))
                path.close()
                path.fill()
            }
        }

        var lineIndex = lineNumber(at: charRange.location) - 1
        while lineIndex < lineStarts.count {
            let start = lineStarts[lineIndex]
            if start > NSMaxRange(charRange) || start > length { break }
            if start == length {
                // Dernière ligne vide (après un retour à la ligne final).
                let extra = layoutManager.extraLineFragmentRect
                if extra.height > 0 {
                    draw(lineIndex + 1, y: extra.minY, height: extra.height)
                    drawGit(line: lineIndex, y: extra.minY, height: extra.height)
                }
                break
            }
            // Ligne masquée par un repli : on saute tout le texte replié d'un coup.
            if start > 0, let storage, storage.attribute(.codeFolded, at: start - 1, effectiveRange: nil) != nil {
                var run = NSRange()
                _ = storage.attribute(.codeFolded, at: start - 1, longestEffectiveRange: &run, in: NSRange(location: 0, length: length))
                lineIndex = max(lineIndex + 1, lineNumber(at: NSMaxRange(run)))
                continue
            }
            let glyph = layoutManager.glyphIndexForCharacter(at: start)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            draw(lineIndex + 1, y: fragment.minY, height: fragment.height)
            drawGit(line: lineIndex, y: fragment.minY, height: fragment.height)
            if let codeView, let region = codeView.foldRegion(headerLine: lineIndex) {
                let folded = codeView.isFolded(region)
                if folded || isHovering { drawChevron(folded: folded, y: fragment.minY, height: fragment.height) }
            }
            lineIndex += 1
        }
    }
}
