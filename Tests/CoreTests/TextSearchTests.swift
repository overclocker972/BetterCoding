import Foundation
import Testing
@testable import Core

@Suite("Rechercher / remplacer")
struct TextSearchTests {
    private func search(_ pattern: String, regex: Bool = false, caseSensitive: Bool = false, wholeWord: Bool = false) throws -> TextSearch {
        try #require(try TextSearch(TextSearchQuery(pattern: pattern, isRegex: regex, caseSensitive: caseSensitive, wholeWord: wholeWord)))
    }

    @Test func emptyPatternGivesNil() throws {
        #expect(try TextSearch(TextSearchQuery(pattern: "")) == nil)
    }

    @Test func invalidRegexThrows() {
        #expect(throws: TextSearchError.invalidPattern("(")) {
            _ = try TextSearch(TextSearchQuery(pattern: "(", isRegex: true))
        }
    }

    @Test func plainTextIsEscaped() throws {
        let text = "a.b axb a.b"
        #expect(try search("a.b").matches(in: text) == [NSRange(location: 0, length: 3), NSRange(location: 8, length: 3)])
    }

    @Test func caseOption() throws {
        let text = "Print print PRINT"
        #expect(try search("print").matches(in: text).count == 3)
        #expect(try search("print", caseSensitive: true).matches(in: text) == [NSRange(location: 6, length: 5)])
    }

    @Test func wholeWordOption() throws {
        let text = "x = x_max + max(x) + éx"
        let found = try search("x", wholeWord: true).matches(in: text)
        #expect(found == [NSRange(location: 0, length: 1), NSRange(location: 16, length: 1)])
    }

    @Test func regexReplaceWithGroups() throws {
        let s = try search(#"(\w+)=(\d+)"#, regex: true)
        let result = s.replacingAll(in: "a=1, b=22", template: "$2=$1")
        #expect(result.text == "1=a, 22=b")
        #expect(result.count == 2)
    }

    @Test func plainReplaceKeepsDollar() throws {
        let result = try search("x").replacingAll(in: "x + x", template: "$1")
        #expect(result.text == "$1 + $1")
    }

    @Test func escapesInTemplate() throws {
        let result = try search(", ", regex: true).replacingAll(in: "a, b", template: #"\n\t"#)
        #expect(result.text == "a\n\tb")
    }

    @Test func replacementForSingleMatch() throws {
        let s = try search(#"\d+"#, regex: true)
        let text = "a1 b22"
        #expect(s.replacement(for: NSRange(location: 4, length: 2), in: text, template: "<$0>") == "<22>")
        #expect(s.replacement(for: NSRange(location: 3, length: 2), in: text, template: "<$0>") == nil)
    }

    @Test func emptyMatchesAreIgnoredAndUTF16Ranges() throws {
        #expect(try search("^", regex: true).matches(in: "a\nb").isEmpty)
        let text = "😀 py 😀 py"
        #expect(try search("py").matches(in: text) == [NSRange(location: 3, length: 2), NSRange(location: 9, length: 2)])
    }

    @Test func limitStopsEarly() throws {
        #expect(try search("a").matches(in: String(repeating: "a", count: 50), limit: 10).count == 10)
    }
}
