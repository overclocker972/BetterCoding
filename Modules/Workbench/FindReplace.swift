import SwiftUI
import AppKit
import Core
import DesignSystem

/// État de la barre « Rechercher / Remplacer » d'un éditeur (⌘F, ⌥⌘F).
///
/// Le texte cherché vit ici ; les correspondances sont recalculées à chaque frappe
/// (dans le champ ou dans l'éditeur) et dessinées par `CodeNSTextView`.
@Observable @MainActor
final class FindController {
    /// Dernier éditeur qui a eu le focus : cible des commandes du menu.
    @ObservationIgnored static weak var current: FindController?

    var isVisible = false
    var showsReplace = false
    var pattern = "" { didSet { if oldValue != pattern { refresh(reveal: true) } } }
    var replacement = ""
    var isRegex = false { didSet { if oldValue != isRegex { refresh(reveal: true) } } }
    var caseSensitive = false { didSet { if oldValue != caseSensitive { refresh(reveal: true) } } }
    var wholeWord = false { didSet { if oldValue != wholeWord { refresh(reveal: true) } } }

    private(set) var matches: [NSRange] = []
    /// Index (dans `matches`) de la correspondance sélectionnée.
    private(set) var current: Int?
    /// Le motif regex est invalide.
    private(set) var hasError = false
    /// Incrémenté pour demander le focus du champ de recherche.
    private(set) var focusRequest = 0

    @ObservationIgnored weak var textView: CodeNSTextView?

    var query: TextSearchQuery {
        TextSearchQuery(pattern: pattern, isRegex: isRegex, caseSensitive: caseSensitive, wholeWord: wholeWord)
    }

    // MARK: Commandes

    /// Ouvre la barre (avec le champ « Remplacer » si demandé) ; une sélection
    /// sur une seule ligne devient le texte cherché.
    func show(replace: Bool) {
        takeSelectionAsPattern()
        showsReplace = replace
        isVisible = true
        focusRequest += 1
        refresh(reveal: false)
        Self.current = self
    }

    /// ⌘E : la sélection devient le texte cherché (sans ouvrir la barre).
    func useSelection() {
        takeSelectionAsPattern()
        Self.current = self
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        push()
        if let textView { textView.window?.makeFirstResponder(textView) }
    }

    func next() { move(forward: true) }
    func previous() { move(forward: false) }

    /// Remplace la correspondance sélectionnée puis passe à la suivante.
    func replace() {
        guard let textView, textView.isEditable else { return }
        if matches.isEmpty { refresh(reveal: false) }
        let selection = textView.selectedRange()
        guard let search = try? TextSearch(query),
              matches.contains(selection),
              let text = search.replacement(for: selection, in: textView.string, template: replacement) else {
            next()
            return
        }
        textView.applyEdits([(selection, text)], primary: 0)
        refresh(reveal: false)
        let after = selection.location + (text as NSString).length
        if let index = matches.firstIndex(where: { $0.location >= after }) ?? (matches.isEmpty ? nil : 0) {
            select(index)
        }
    }

    /// Remplace tout, en une seule étape d'annulation.
    func replaceAll() {
        guard let textView, textView.isEditable, let search = try? TextSearch(query) else { return }
        let edits = search.replaceAllEdits(in: textView.string, template: replacement)
        guard let first = edits.first else { NSSound.beep(); return }
        textView.applyEdits(edits, primary: 0)
        textView.setCarets([Caret(at: first.range.location)], primary: 0)
        refresh(reveal: false)
    }

    /// Le texte de l'éditeur a changé (frappe, IA, autre document).
    func textDidChange() {
        guard isVisible else { return }
        refresh(reveal: false)
    }

    // MARK: Interne

    /// Recalcule les correspondances ; `reveal` sélectionne la plus proche du curseur.
    func refresh(reveal: Bool) {
        guard let textView else { return }
        hasError = false
        matches = []
        current = nil
        do {
            if let search = try TextSearch(query) { matches = search.matches(in: textView.string) }
        } catch {
            hasError = true
        }
        let selection = textView.selectedRange()
        if let exact = matches.firstIndex(of: selection) {
            current = exact
        } else if reveal, !matches.isEmpty {
            select(matches.firstIndex { $0.location >= selection.location } ?? 0)
            return
        }
        push()
    }

    private func move(forward: Bool) {
        guard let textView else { return }
        if !isVisible || matches.isEmpty { refresh(reveal: false) }
        guard !matches.isEmpty else { NSSound.beep(); return }
        let selection = textView.selectedRange()
        let index: Int
        if forward {
            index = matches.firstIndex { $0.location >= NSMaxRange(selection) && $0 != selection } ?? 0
        } else {
            index = matches.lastIndex { NSMaxRange($0) <= selection.location && $0 != selection } ?? matches.count - 1
        }
        select(index)
    }

    private func select(_ index: Int) {
        guard let textView, matches.indices.contains(index) else { return }
        current = index
        let range = matches[index]
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        if textView.window?.firstResponder === textView || !isVisible {
            textView.showFindIndicator(for: range)
        }
        push()
    }

    /// Transmet les surlignages à l'éditeur (rien quand la barre est fermée).
    private func push() {
        guard let textView else { return }
        textView.findMatches = isVisible ? matches : []
        textView.currentFindMatch = isVisible ? current.map { matches[$0] } : nil
        textView.setNeedsDisplay(textView.visibleRect)
    }

    private func takeSelectionAsPattern() {
        guard let textView else { return }
        let selection = textView.selectedRange()
        guard selection.length > 0, selection.length <= 500 else { return }
        let selected = (textView.string as NSString).substring(with: selection)
        guard !selected.contains(where: \.isNewline) else { return }
        pattern = isRegex ? NSRegularExpression.escapedPattern(for: selected) : selected
    }
}

// MARK: - Barre

/// Barre fine au-dessus de l'éditeur : rechercher, options, remplacer.
struct FindBar: View {
    @Bindable var controller: FindController
    @FocusState private var focus: Field?

    private enum Field { case find, replace }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button { controller.showsReplace.toggle() } label: {
                Image(systemName: controller.showsReplace ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 16, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("find.toggleReplace"))
            .accessibilityLabel(Text(l: "find.toggleReplace"))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    TextField(L("find.placeholder"), text: $controller.pattern)
                        .textFieldStyle(.roundedBorder)
                        .focused($focus, equals: .find)
                        .frame(minWidth: 140, maxWidth: 260)
                        .onKeyPress(.return, phases: .down) { press in
                            if press.modifiers.contains(.shift) { controller.previous() } else { controller.next() }
                            return .handled
                        }
                        .onKeyPress(.escape) { controller.hide(); return .handled }
                    option("Aa", "find.caseSensitive", $controller.caseSensitive)
                    option("[ab]", "find.wholeWord", $controller.wholeWord)
                    option(".*", "find.regex", $controller.isRegex)
                    counter
                    iconButton("chevron.up", "find.previous", action: controller.previous)
                    iconButton("chevron.down", "find.next", action: controller.next)
                    Spacer(minLength: 0)
                    iconButton("xmark", "find.close", action: controller.hide)
                }
                if controller.showsReplace {
                    HStack(spacing: 4) {
                        TextField(L("find.replacePlaceholder"), text: $controller.replacement)
                            .textFieldStyle(.roundedBorder)
                            .focused($focus, equals: .replace)
                            .frame(minWidth: 140, maxWidth: 260)
                            .onKeyPress(.return, phases: .down) { _ in controller.replace(); return .handled }
                            .onKeyPress(.escape) { controller.hide(); return .handled }
                        Button(L("find.replace"), action: controller.replace)
                            .disabled(controller.matches.isEmpty)
                        Button(L("find.replaceAll"), action: controller.replaceAll)
                            .disabled(controller.matches.isEmpty)
                    }
                    .controlSize(.small)
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Palette.editorChrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .onAppear { focus = .find }
        .onChange(of: controller.focusRequest) { focus = .find }
    }

    private var counter: some View {
        Group {
            if controller.hasError {
                Text(l: "find.invalid").foregroundStyle(.red)
            } else if controller.pattern.isEmpty {
                Text(verbatim: "")
            } else if controller.matches.isEmpty {
                Text(l: "find.noResults").foregroundStyle(.secondary)
            } else {
                let total = controller.matches.count >= TextSearch.maxMatches ? "\(TextSearch.maxMatches)+" : "\(controller.matches.count)"
                Text(verbatim: "\(controller.current.map { String($0 + 1) } ?? "–")/\(total)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption.monospacedDigit())
        .lineLimit(1)
        .frame(minWidth: 70)
    }

    private func option(_ symbol: String, _ key: String.LocalizationValue, _ value: Binding<Bool>) -> some View {
        let label = L(key)
        return Button { value.wrappedValue.toggle() } label: {
            Text(verbatim: symbol)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .frame(minWidth: 22, minHeight: 20)
                .padding(.horizontal, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(value.wrappedValue ? Color.accentColor.opacity(0.25) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(value.wrappedValue ? Color.accentColor : .secondary)
        .help(label)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(value.wrappedValue ? .isSelected : [])
    }

    private func iconButton(_ systemName: String, _ key: String.LocalizationValue, action: @escaping () -> Void) -> some View {
        let label = L(key)
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(Text(verbatim: label))
    }
}

// MARK: - Éditeur

extension CodeNSTextView {
    /// Fond jaune pâle sous chaque correspondance visible (orange pour la sélectionnée).
    func drawFindMatches(in dirtyRect: NSRect) {
        guard !findMatches.isEmpty, let layoutManager, let textContainer else { return }
        let origin = textContainerOrigin
        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: textContainer)
        let visible = layoutManager.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        // Les correspondances sont triées : on saute directement à la première visible.
        var low = 0, high = findMatches.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(findMatches[mid]) < visible.location { low = mid + 1 } else { high = mid }
        }
        let other = NSColor.systemYellow.withAlphaComponent(0.3)
        let selected = NSColor.systemOrange.withAlphaComponent(0.55)
        for match in findMatches[low...] {
            if match.location > NSMaxRange(visible) { break }
            let glyphs = layoutManager.glyphRange(forCharacterRange: match, actualCharacterRange: nil)
            (match == currentFindMatch ? selected : other).setFill()
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: textContainer
            ) { rect, _ in
                let box = rect.offsetBy(dx: origin.x, dy: origin.y)
                guard box.intersects(dirtyRect) else { return }
                NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2).fill()
            }
        }
    }

    // Le menu Édition › Rechercher standard (⌘F, ⌥⌘F, ⌘G, ⇧⌘G, ⌘E) pilote notre barre.

    override func performTextFinderAction(_ sender: Any?) {
        guard findController != nil, let tag = (sender as? any NSValidatedUserInterfaceItem)?.tag,
              let action = NSTextFinder.Action(rawValue: tag) else {
            super.performTextFinderAction(sender)
            return
        }
        perform(findAction: action)
    }

    override func performFindPanelAction(_ sender: Any?) {
        guard findController != nil, let tag = (sender as? any NSValidatedUserInterfaceItem)?.tag,
              let action = NSTextFinder.Action(rawValue: tag) else {
            super.performFindPanelAction(sender)
            return
        }
        perform(findAction: action)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if findController != nil,
           item.action == #selector(performTextFinderAction(_:)) || item.action == #selector(performFindPanelAction(_:)) {
            return NSTextFinder.Action(rawValue: item.tag).map(Self.handledFindActions.contains) ?? false
        }
        if item.action == #selector(formatDocument(_:)) || item.action == #selector(fixLintProblems(_:)) {
            return canRunRuff
        }
        return super.validateUserInterfaceItem(item)
    }

    private static let handledFindActions: Set<NSTextFinder.Action> = [
        .showFindInterface, .showReplaceInterface, .nextMatch, .previousMatch,
        .setSearchString, .replace, .replaceAndFind, .replaceAll, .hideFindInterface,
    ]

    private func perform(findAction action: NSTextFinder.Action) {
        guard let findController else { return }
        switch action {
        case .showFindInterface: findController.show(replace: false)
        case .showReplaceInterface: findController.show(replace: true)
        case .nextMatch: findController.next()
        case .previousMatch: findController.previous()
        case .setSearchString: findController.useSelection()
        case .replace, .replaceAndFind: findController.replace()
        case .replaceAll: findController.replaceAll()
        case .hideFindInterface: findController.hide()
        default: NSSound.beep()
        }
    }
}
