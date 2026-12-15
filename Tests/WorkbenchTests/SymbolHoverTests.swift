import AppKit
import Testing
@testable import Workbench

/// Survol des symboles : repérage du mot sous la souris et mise en forme de la bulle.
@MainActor
@Suite("SymbolHover")
struct SymbolHoverTests {
    private func editor(_ text: String) -> CodeNSTextView {
        let textView = CodeNSTextView(usingTextLayoutManager: false)
        textView.isRichText = false
        textView.string = text
        return textView
    }

    @Test func identifierUnderIndex() {
        let textView = editor("print(ma_valeur2 + é)")
        #expect(textView.identifierRange(at: 0) == NSRange(location: 0, length: 5))
        #expect(textView.identifierRange(at: 10) == NSRange(location: 6, length: 10))
        #expect(textView.identifierRange(at: 15) == NSRange(location: 6, length: 10))
        #expect(textView.identifierRange(at: 19) == NSRange(location: 19, length: 1))
        #expect(textView.identifierRange(at: 5) == nil)  // (
        #expect(textView.identifierRange(at: 17) == nil)  // +
        #expect(textView.identifierRange(at: -1) == nil)
        #expect(textView.identifierRange(at: 999) == nil)
    }

    @Test func hoverTextSplitsCodeAndProse() {
        let text = CodeNSTextView.symbolHoverText("\n```python\ndef carre(x)\n```\n\nCalcule le carré.\n\n", fontSize: 13)
        #expect(text.string == "def carre(x)\n\nCalcule le carré.")
        let codeFont = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(codeFont?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true)
        let proseFont = text.attribute(.font, at: text.length - 2, effectiveRange: nil) as? NSFont
        #expect(proseFont?.fontDescriptor.symbolicTraits.contains(.monoSpace) == false)
    }
}
