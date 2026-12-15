import AppKit
import Testing
@testable import Workbench

/// Barre ⌘F branchée sur un vrai éditeur (sans fenêtre).
@MainActor
@Suite("Barre Rechercher / Remplacer")
struct FindControllerTests {
    private func editor(_ text: String) -> (FindController, CodeNSTextView) {
        let textView = CodeNSTextView(usingTextLayoutManager: false)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.string = text
        let find = FindController()
        find.textView = textView
        textView.findController = find
        return (find, textView)
    }

    @Test("Ouvrir la barre reprend la sélection et surligne les résultats")
    func showUsesSelection() {
        let (find, textView) = editor("total = 0\nfor x in range(3):\n    total += x\n")
        textView.setSelectedRange(NSRange(location: 0, length: 5))
        find.show(replace: false)
        #expect(find.isVisible)
        #expect(find.pattern == "total")
        #expect(find.matches.count == 2)
        #expect(find.current == 0)
        #expect(textView.findMatches == find.matches)
        #expect(textView.currentFindMatch == NSRange(location: 0, length: 5))

        find.hide()
        #expect(textView.findMatches.isEmpty)
        #expect(textView.currentFindMatch == nil)
    }

    @Test("Suivant / précédent font le tour du fichier")
    func nextAndPreviousWrap() {
        let (find, textView) = editor("a b a b a")
        find.show(replace: false)
        find.pattern = "a"
        #expect(find.matches.map(\.location) == [0, 4, 8])
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        find.next()
        #expect(textView.selectedRange() == NSRange(location: 0, length: 1))
        find.next()
        #expect(textView.selectedRange() == NSRange(location: 4, length: 1))
        find.next()
        find.next()
        #expect(textView.selectedRange() == NSRange(location: 0, length: 1))
        find.previous()
        #expect(textView.selectedRange() == NSRange(location: 8, length: 1))
        #expect(find.current == 2)
    }

    @Test("Remplacer change la sélection puis passe au suivant")
    func replaceOne() {
        let (find, textView) = editor("x = 1\ny = x + x\n")
        find.show(replace: true)
        find.wholeWord = true
        find.pattern = "x"
        find.replacement = "valeur"
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        find.next()
        find.replace()
        #expect(textView.string == "valeur = 1\ny = x + x\n")
        #expect(find.matches.count == 2)
        #expect(textView.selectedRange() == find.matches[0])
    }

    @Test("Tout remplacer (regex, groupes)")
    func replaceAllRegex() {
        let (find, textView) = editor("print 'a'\nprint 'b'\n")
        find.show(replace: true)
        find.isRegex = true
        find.pattern = #"print '(\w)'"#
        find.replacement = #"print("$1")"#
        find.replaceAll()
        #expect(textView.string == "print(\"a\")\nprint(\"b\")\n")
        #expect(find.matches.isEmpty)
        #expect(textView.carets.count <= 1)
    }

    @Test("Motif regex invalide : message, aucun surlignage")
    func invalidRegex() {
        let (find, textView) = editor("abc")
        find.show(replace: false)
        find.isRegex = true
        find.pattern = "("
        #expect(find.hasError)
        #expect(find.matches.isEmpty)
        #expect(textView.findMatches.isEmpty)
        find.pattern = "b"
        #expect(!find.hasError)
        #expect(find.matches == [NSRange(location: 1, length: 1)])
    }

    @Test("Une frappe dans l'éditeur met les résultats à jour")
    func followsEdits() {
        let (find, textView) = editor("chat")
        find.show(replace: false)
        find.pattern = "chat"
        #expect(find.matches.count == 1)
        textView.string = "chat chat"
        find.textDidChange()
        #expect(find.matches.count == 2)
    }
}
