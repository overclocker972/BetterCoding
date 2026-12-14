import Testing
import Core

@Suite("Blocs Markdown (cellules de texte)")
struct MarkdownBlocksTests {
    @Test func headingsAndParagraphs() {
        let blocks = MarkdownBlock.parse("# Titre\n\nUne ligne\nla suite\n\n## Sous-titre ##")
        #expect(blocks == [
            .heading(level: 1, text: "Titre"),
            .paragraph("Une ligne\nla suite"),
            .heading(level: 2, text: "Sous-titre"),
        ])
    }

    @Test func hashtagIsNotAHeading() {
        #expect(MarkdownBlock.parse("#python") == [.paragraph("#python")])
        #expect(MarkdownBlock.parse("####### trop") == [.paragraph("####### trop")])
    }

    @Test func lists() {
        let blocks = MarkdownBlock.parse("- un\n  * deux\n1. trois\n2) quatre\n- [ ] à faire\n- [x] fait")
        #expect(blocks == [
            .listItem(marker: "•", text: "un", depth: 0),
            .listItem(marker: "•", text: "deux", depth: 1),
            .listItem(marker: "1.", text: "trois", depth: 0),
            .listItem(marker: "2.", text: "quatre", depth: 0),
            .listItem(marker: "☐", text: "à faire", depth: 0),
            .listItem(marker: "☑", text: "fait", depth: 0),
        ])
    }

    @Test func fencedCodeKeepsItsLines() {
        let blocks = MarkdownBlock.parse("Avant\n```python\nx = 1\n\n# pas un titre\n```\nAprès")
        #expect(blocks == [
            .paragraph("Avant"),
            .code(language: "python", text: "x = 1\n\n# pas un titre"),
            .paragraph("Après"),
        ])
    }

    @Test func unclosedFenceRunsToTheEnd() {
        #expect(MarkdownBlock.parse("~~~\na\nb") == [.code(language: "", text: "a\nb")])
    }

    @Test func quotesAndRules() {
        let blocks = MarkdownBlock.parse("> une\n> citation\n\n---\n* * *\ntexte")
        #expect(blocks == [.quote("une\ncitation"), .rule, .rule, .paragraph("texte")])
    }

    @Test func emptyTextHasNoBlock() {
        #expect(MarkdownBlock.parse("").isEmpty)
        #expect(MarkdownBlock.parse("\n  \n").isEmpty)
    }
}
