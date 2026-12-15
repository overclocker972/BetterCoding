import AppKit
import Core
import Testing
@testable import Workbench

/// Accolades colorées et paire encadrée, sur un vrai éditeur (sans fenêtre).
@MainActor
@Suite("Accolades dans l'éditeur")
struct BracketHighlightingTests {
    private func editor(_ text: String, language: SyntaxLanguage = .python) -> (CodeNSTextView, SyntaxHighlighter) {
        let textView = CodeNSTextView(usingTextLayoutManager: false)
        textView.isRichText = false
        let highlighter = SyntaxHighlighter()
        highlighter.language = language
        textView.textStorage?.delegate = highlighter
        textView.string = text
        highlighter.highlightAll(textView.textStorage)
        textView.updateBrackets()
        return (textView, highlighter)
    }

    private func color(at location: Int, in textView: CodeNSTextView) -> NSColor? {
        textView.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: location, effectiveRange: nil) as? NSColor
    }

    @Test("Les accolades d'une chaîne ne comptent pas")
    func stringsAreInert() {
        let (textView, _) = editor("print(\"(\")\n")
        #expect(textView.brackets.map(\.location) == [5, 9])
        #expect(color(at: 5, in: textView) != nil)
        #expect(color(at: 7, in: textView) == nil)
    }

    @Test("Couleur selon le niveau, rouge si orpheline")
    func colorsByDepth() {
        let (textView, _) = editor("a = [(1)] )\n")
        #expect(color(at: 4, in: textView) == CodeNSTextView.bracketColor(depth: 0))
        #expect(color(at: 5, in: textView) == CodeNSTextView.bracketColor(depth: 1))
        #expect(color(at: 10, in: textView) == CodeNSTextView.unmatchedBracketColor)
    }

    @Test("Pas de couleur en texte brut ni quand l'option est coupée")
    func disabled() {
        let (plain, _) = editor("(a)", language: .plain)
        #expect(color(at: 0, in: plain) == nil)

        let (textView, _) = editor("(a)")
        #expect(color(at: 0, in: textView) != nil)
        textView.colorsBrackets = false
        textView.updateBrackets()
        #expect(color(at: 0, in: textView) == nil)
    }

    @Test("Le curseur à côté d'une accolade encadre la paire")
    func caretMatch() {
        let (textView, _) = editor("f(x[0])\n")
        textView.setSelectedRange(NSRange(location: 1, length: 0))
        #expect(textView.bracketMatch == [1, 6])
        textView.setSelectedRange(NSRange(location: 5, length: 0))
        #expect(textView.bracketMatch == [3, 5])
        textView.setSelectedRange(NSRange(location: 1, length: 2))
        #expect(textView.bracketMatch.isEmpty)
    }
}
