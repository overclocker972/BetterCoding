import Testing
@testable import Core

@Suite struct CodeExportTests {
    @Test func segmentsCoverTheWholeLine() {
        let lines = CodeExport.lines(of: "def f(x):\n    return \"a<b\"  # note", language: .python)
        #expect(lines.count == 2)
        #expect(lines[0].map(\.text).joined() == "def f(x):")
        #expect(lines[1].map(\.text).joined() == "    return \"a<b\"  # note")
        #expect(lines[0].first == CodeExport.Segment("def", .keyword))
        #expect(lines[1].contains(CodeExport.Segment("\"a<b\"", .string)))
        #expect(lines[1].last?.kind == .comment)
    }

    @Test func multilineStateIsCarried() {
        let lines = CodeExport.lines(of: "x = \"\"\"un\ndeux\"\"\"\ny = 1", language: .python)
        #expect(lines[1] == [CodeExport.Segment("deux\"\"\"", .string)])
        #expect(lines[2].contains(CodeExport.Segment("1", .number)))
    }

    @Test func windowsLineEndingsAreDropped() {
        let lines = CodeExport.lines(of: "a\r\nb", language: .plain)
        #expect(lines == [[CodeExport.Segment("a")], [CodeExport.Segment("b")]])
    }

    @Test func htmlIsEscapedAndColored() {
        let html = CodeExport.htmlDocument(title: "a<b>.py", text: "if a < b:\n    print('&')",
                                           language: .python, theme: .light)
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("<title>a&lt;b&gt;.py</title>"))
        #expect(html.contains("a &lt; b:"))
        #expect(html.contains("&amp;"))
        #expect(!html.contains("print('&')"))
        #expect(html.contains("color:#AD3DA4"))   // mot-clé « if » du thème clair
        #expect(html.contains("1  </span>"))       // numéros de ligne
    }

    @Test func lineNumbersArePaddedAndOptional() {
        let text = (1...10).map { "x\($0)" }.joined(separator: "\n")
        let with = CodeExport.htmlBlock(text, language: .plain, theme: .dark, lineNumbers: true)
        #expect(with.contains("> 1  </span>"))
        #expect(with.contains(">10  </span>"))
        let without = CodeExport.htmlBlock(text, language: .plain, theme: .dark, lineNumbers: false)
        #expect(!without.contains("class=\"ln\""))
    }

    @Test func themesAreComplete() {
        for theme in CodeTheme.all {
            for kind in SyntaxKind.allCases { #expect(theme.colors[kind] != nil, "\(theme.id) \(kind)") }
            #expect(CodeTheme.named(theme.id) == theme)
        }
        #expect(CodeTheme.named("inconnu") == .dark)
    }
}
