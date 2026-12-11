import Testing
@testable import AIEngine

@Suite("Blocs de code et diff")
struct CodeDiffTests {
    @Test func extractsBlocksAndProse() {
        let reply = """
        Voici la correction :
        ```python
        print("ok")
        x = 2
        ```
        Et un second :
        ```
        y = 3
        """
        let blocks = CodeBlock.extract(from: reply)
        #expect(blocks.count == 2)
        #expect(blocks[0] == CodeBlock(language: "python", code: "print(\"ok\")\nx = 2"))
        #expect(blocks[1].language.isEmpty)
        #expect(blocks[1].code == "y = 3")
        #expect(CodeBlock.prose(in: reply) == "Voici la correction :\nEt un second :")
    }

    @Test func segmentsKeepOrderAndOpenBlock() {
        let text = "Voici :\n```python\nprint(1)\n```\nEnsuite\n\n```js\nlet a"
        let segments = CodeBlock.segments(in: text)
        #expect(segments == [
            .prose("Voici :"),
            .code(CodeBlock(language: "python", code: "print(1)")),
            .prose("Ensuite"),
            .code(CodeBlock(language: "js", code: "let a")),
        ])
        #expect(CodeBlock.segments(in: "  \n").isEmpty)
    }

    @Test func identicalTextsHaveNoChanges() {
        let diff = LineDiff(old: "a\nb\n", new: "a\nb\n")
        #expect(!diff.hasChanges)
        #expect(diff.lines.count == 2)
    }

    @Test func diffCountsChangesAndNumbersLines() {
        let diff = LineDiff(old: "a\nb\nc\nd", new: "a\nB\nc\nd\ne")
        #expect(diff.addedCount == 2)
        #expect(diff.removedCount == 1)
        let removed = diff.lines.first { $0.kind == .removed }
        #expect(removed?.text == "b")
        #expect(removed?.oldNumber == 2)
        let added = diff.lines.filter { $0.kind == .added }
        #expect(added.map(\.text) == ["B", "e"])
        #expect(added.map(\.newNumber) == [2, 5])
        // Dans un bloc modifié, la suppression vient avant l'ajout.
        let kinds = diff.lines.map(\.kind)
        #expect(kinds.firstIndex(of: .removed)! < kinds.firstIndex(of: .added)!)
    }

    @Test func diffRebuildsBothTexts() {
        let old = (1...60).map { "ligne \($0)" }
        var new = old
        new.remove(at: 10)
        new.insert("nouvelle", at: 30)
        new[50] = "changée"
        let diff = LineDiff(oldLines: old, newLines: new)
        #expect(diff.lines.filter { $0.kind != .added }.map(\.text) == old)
        #expect(diff.lines.filter { $0.kind != .removed }.map(\.text) == new)
    }

    @Test func patchReplacesWholeTextKeepingFinalNewline() {
        #expect(CodePatch.apply(replacement: "b\n\n", to: "a\n") == "b\n")
        #expect(CodePatch.apply(replacement: "b", to: "a") == "b")
    }

    @Test func patchReplacesLineRange() {
        let text = "1\n2\n3\n4\n5\n"
        #expect(CodePatch.apply(replacement: "deux\ntrois\nbis", to: text, lines: 2...3) == "1\ndeux\ntrois\nbis\n4\n5\n")
        #expect(CodePatch.original(of: text, lines: 2...3) == "2\n3")
        #expect(CodePatch.apply(replacement: "6", to: text, lines: 6...6) == "1\n2\n3\n4\n5\n6\n")
    }
}
