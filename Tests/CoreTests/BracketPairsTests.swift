import Foundation
import Testing
@testable import Core

@Suite("Accolades : paires et niveaux")
struct BracketPairsTests {
    private func scan(_ text: String, inert: [NSRange] = []) -> [Bracket] {
        BracketPairs.scan(text as NSString, inert: inert)
    }

    @Test func depthsAndPartners() {
        // f(a[b{c}])
        let brackets = scan("f(a[b{c}])")
        #expect(brackets.map(\.location) == [1, 3, 5, 7, 8, 9])
        #expect(brackets.map(\.depth) == [0, 1, 2, 2, 1, 0])
        #expect(brackets[0].partner == 9)
        #expect(brackets[5].partner == 1)
        #expect(brackets[2].partner == 7)
        #expect(brackets.map(\.isOpening) == [true, true, true, false, false, false])
    }

    @Test func siblingsShareDepth() {
        let brackets = scan("() []")
        #expect(brackets.map(\.depth) == [0, 0, 0, 0])
        #expect(brackets[2].partner == 4)
    }

    @Test func unmatchedBrackets() {
        let brackets = scan("(]")
        #expect(brackets.count == 2)
        #expect(brackets.allSatisfy { $0.depth == -1 && $0.partner == nil })

        let extra = scan("())")
        #expect(extra[0].partner == 1)
        #expect(extra[2].depth == -1)
    }

    @Test func mismatchedCloserKeepsStack() {
        // Le « ] » isolé ne ferme pas la parenthèse.
        let brackets = scan("(])")
        #expect(brackets[0].partner == 2)
        #expect(brackets[1].depth == -1)
    }

    @Test func inertRangesAreSkipped() {
        // print("(") → la parenthèse dans la chaîne ne compte pas.
        let text = "print(\"(\")"
        let brackets = scan(text, inert: [NSRange(location: 6, length: 3)])
        #expect(brackets.map(\.location) == [5, 9])
        #expect(brackets[0].partner == 9)
    }

    @Test func matchAtCaretOrBefore() {
        let brackets = scan("a(b)c")
        #expect(BracketPairs.match(at: 1, in: brackets).map { [$0.0, $0.1] } == [1, 3])
        #expect(BracketPairs.match(at: 4, in: brackets).map { [$0.0, $0.1] } == [1, 3])
        #expect(BracketPairs.match(at: 0, in: brackets) == nil)
        #expect(BracketPairs.match(at: 1, in: scan("a(b")) == nil)
    }

    @Test func emptyAndPlainText() {
        #expect(scan("").isEmpty)
        #expect(scan("bonjour").isEmpty)
    }
}
