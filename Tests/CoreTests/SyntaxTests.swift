import Foundation
import Testing
@testable import Core

@Suite("Coloration syntaxique")
struct SyntaxTests {
    /// Jetons d'une ligne sous la forme "kind:texte".
    private func tokens(_ line: String, _ language: SyntaxLanguage, state: LexState? = nil) -> (list: [String], end: LexState) {
        let tokenizer = SyntaxTokenizer(language: language)
        let chars = Array(line.utf16)
        let result = tokenizer.tokenize(line: chars, state: state ?? tokenizer.initialState)
        let list = result.tokens.map { token in
            let slice = Array(chars[token.start..<(token.start + token.length)])
            return "\(token.kind):\(String(decoding: slice, as: UTF16.self))"
        }
        return (list, result.end)
    }

    @Test func languageFromFileName() {
        #expect(SyntaxLanguage(fileName: "main.py") == .python)
        #expect(SyntaxLanguage(fileName: "index.HTML") == .html)
        #expect(SyntaxLanguage(fileName: "App.tsx") == .typescript)
        #expect(SyntaxLanguage(fileName: "Makefile") == .shell)
        #expect(SyntaxLanguage(fileName: "notes.txt") == .plain)
    }

    @Test func python() {
        let r = tokens("def hello(name): return len(name)  # fin", .python)
        #expect(r.list == ["keyword:def", "function:hello", "keyword:return", "builtin:len", "comment:# fin"])
        #expect(r.end == .normal)
    }

    @Test func pythonTripleQuotedStringSpansLines() {
        let a = tokens("x = \"\"\"début", .python)
        #expect(a.end == .string(quote: 34, count: 3))
        let b = tokens("fin\"\"\" + 1", .python, state: a.end)
        #expect(b.list.first == "string:fin\"\"\"")
        #expect(b.list.contains("number:1"))
        #expect(b.end == .normal)
    }

    @Test func swift() {
        let r = tokens("@MainActor final class Foo: Bar {", .swift)
        #expect(r.list.contains("attribute:@MainActor"))
        #expect(r.list.contains("keyword:final"))
        #expect(r.list.contains("keyword:class"))
        #expect(r.list.contains("type:Foo"))
        #expect(r.list.contains("type:Bar"))
    }

    @Test func blockCommentSpansLines() {
        let a = tokens("let a = 1 /* début", .javascript)
        #expect(a.end == .blockComment)
        let b = tokens("fin */ let b", .javascript, state: a.end)
        #expect(b.list.first == "comment:fin */")
        #expect(b.list.contains("keyword:let"))
        #expect(b.end == .normal)
    }

    @Test func htmlWithScript() {
        let r = tokens("<script>let a = \"x\";</script>", .html)
        #expect(r.list.contains("tag:<script"))
        #expect(r.list.contains("tag:</script"))
        #expect(r.list.contains("keyword:let"))
        #expect(r.list.contains("string:\"x\""))
        #expect(r.end == .normal)
    }

    @Test func htmlStyleBlockKeepsCSSState() {
        let open = tokens("<style>", .html)
        #expect(open.end == .style(.css(depth: 0, inComment: false)))
        let r = tokens("body { color: red; }", .html, state: open.end)
        #expect(r.list.contains("tag:body"))
        #expect(r.list.contains("property:color"))
        #expect(r.end == .style(.css(depth: 0, inComment: false)))
    }

    @Test func htmlAttributes() {
        let r = tokens("<a href=\"/x\" class=menu>Lien</a>", .html)
        #expect(r.list.contains("attribute:href"))
        #expect(r.list.contains("string:\"/x\""))
        #expect(r.list.contains("attribute:class"))
    }

    @Test func css() {
        let r = tokens(".btn:hover { margin: 0 4px; }", .css)
        #expect(r.list.contains("type:.btn"))
        #expect(r.list.contains("property:margin"))
        #expect(r.list.contains("number:4px"))
        #expect(r.end == .css(depth: 0, inComment: false))
        #expect(tokens("a {", .css).end == .css(depth: 1, inComment: false))
    }

    @Test func jsonKeysAreProperties() {
        let r = tokens("{\"nom\": \"Léa\", \"age\": 7, \"ok\": true}", .json)
        #expect(r.list.contains("property:\"nom\""))
        #expect(r.list.contains("string:\"Léa\""))
        #expect(r.list.contains("number:7"))
        #expect(r.list.contains("keyword:true"))
    }

    @Test func markdown() {
        #expect(tokens("# Titre", .markdown).list == ["heading:# Titre"])
        let fence = tokens("```swift", .markdown)
        #expect(fence.end == .fencedCode)
        #expect(tokens("let x = 1", .markdown, state: .fencedCode).end == .fencedCode)
        #expect(tokens("```", .markdown, state: .fencedCode).end == .normal)
    }

    // MARK: - Incrémental

    /// Générateur pseudo-aléatoire reproductible.
    private struct LCG {
        var seed: UInt64
        mutating func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(max(bound, 1)))
        }
    }

    private func checkRandomEdits(_ initial: String, language: SyntaxLanguage, pieces: [String], seed: UInt64) {
        let storage = NSMutableString(string: initial)
        let syntax = IncrementalSyntax(language: language)
        syntax.reset(text: storage) { _, _, _ in }
        var rng = LCG(seed: seed)
        for step in 0..<300 {
            let length = storage.length
            let location = rng.next(length + 1)
            let removed = min(rng.next(6), length - location)
            let piece = rng.next(3) == 0 ? "" : pieces[rng.next(pieces.count)]
            storage.replaceCharacters(in: NSRange(location: location, length: removed), with: piece)
            let added = (piece as NSString).length
            syntax.edit(
                text: storage,
                editedRange: NSRange(location: location, length: added),
                delta: added - removed
            ) { _, _, _ in }

            let full = IncrementalSyntax(language: language)
            full.reset(text: storage) { _, _, _ in }
            #expect(syntax.lineStarts == full.lineStarts, "étape \(step)")
            #expect(syntax.lineStates == full.lineStates, "étape \(step)")
            if syntax.lineStates != full.lineStates || syntax.lineStarts != full.lineStarts { return }
        }
    }

    @Test func incrementalMatchesFullPython() {
        let text = "def f(x):\n    \"\"\"doc\n    suite\"\"\"\n    return x + 1  # ok\n\nprint(f(2))\n"
        checkRandomEdits(text, language: .python, pieces: ["\n", "\"\"\"", "#", "'", "\"", "x = 1\n", "\\", "(", ")"], seed: 42)
    }

    @Test func incrementalMatchesFullHTML() {
        let text = "<html>\n<style>\nbody { color: red; }\n</style>\n<script>\nlet a = 1; /* c */\n</script>\n<!-- note -->\n<p class=\"x\">Bonjour</p>\n</html>\n"
        checkRandomEdits(text, language: .html, pieces: ["\n", "<", ">", "\"", "/*", "*/", "<!--", "-->", "</script>", "<style>", "{", "}"], seed: 7)
    }

    @Test func editEmitsOnlyTouchedLines() {
        let storage = NSMutableString(string: "a = 1\nb = 2\nc = 3\n")
        let syntax = IncrementalSyntax(language: .python)
        syntax.reset(text: storage) { _, _, _ in }
        storage.replaceCharacters(in: NSRange(location: 6, length: 0), with: "x")
        var emitted: [Int] = []
        syntax.edit(text: storage, editedRange: NSRange(location: 6, length: 1), delta: 1) { start, _, _ in emitted.append(start) }
        #expect(emitted == [6])
        #expect(syntax.lineStarts == [0, 6, 13, 19])
    }
}

// MARK: - Repli de code

@Suite struct FoldRangesTests {
    private func spans(_ text: String) -> [String] {
        FoldRanges.regions(in: text as NSString).map { "\($0.startLine)-\($0.endLine)" }
    }

    @Test func bracesHideBodyButKeepClosingLine() {
        let text = "func a() {\n    let x = 1\n    if x {\n        y()\n    }\n}\n"
        #expect(spans(text) == ["0-4", "2-3"])
        let region = FoldRanges.regions(in: text as NSString)[0]
        let hidden = (text as NSString).substring(with: region.hiddenRange)
        #expect(hidden == "\n    let x = 1\n    if x {\n        y()\n    }")
    }

    @Test func pythonTrailingBlankLinesStayVisible() {
        let text = "def f():\n    a = 1\n\n    b = 2\n\n\ndef g():\n    pass"
        #expect(spans(text) == ["0-3", "6-7"])
        let last = FoldRanges.regions(in: text as NSString)[1]
        #expect(NSMaxRange(last.hiddenRange) == (text as NSString).length)
    }

    @Test func flatTextHasNoRegions() {
        #expect(spans("a\nb\n\nc\n").isEmpty)
        #expect(spans("").isEmpty)
    }

    @Test func tabsCountAsIndentation() {
        #expect(spans("<ul>\n\t<li>x</li>\n</ul>") == ["0-1"])
    }

    @Test func windowsLineEndings() {
        let text = "if a:\r\n    b\r\nc\r\n"
        let region = FoldRanges.regions(in: text as NSString)[0]
        #expect((text as NSString).substring(with: region.hiddenRange) == "\r\n    b")
    }
}
